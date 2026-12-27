{% skip_file if flag?(:api_only) %}

module Invidious::Routes::Recommendations
  extend self

  # The feed itself
  def feed(env)
    preferences = env.get("preferences").as(Preferences)
    locale = preferences.locale

    return env.redirect "/" if !preferences.recommendations || !(user = env.get?("user").try &.as(User))

    page = env.params.query["page"]?.try &.to_i?.try &.clamp(1, 1000) || 1
    filter = env.params.query["filter"]?.presence

    # Without a list id it's a new visit, so make a new list. The links to the next pages and to
    # the topics have the id: they show the same list, no video comes twice.
    list = Invidious::Recommendations::Feed.find(user, env.params.query["list"]?)
    list ||= Invidious::Recommendations::Feed.create(user)

    max_results = preferences.max_results.clamp(1, MAX_ITEMS_PER_PAGE)
    items, show_next = Invidious::Recommendations::Feed.page(list, user, filter, page, max_results)

    base_url = "/feed/recommended?list=#{list.id}"
    page_url = filter ? "#{base_url}&filter=#{URI.encode_www_form(filter)}" : base_url

    templated "feeds/recommended"
  end

  # List of everything that the user has hidden
  def manager(env)
    locale = env.get("preferences").as(Preferences).locale
    return env.redirect "/" if !(user = env.get?("user").try &.as(User))

    videos, channels = Database::Recommendations.select_feedback(user).partition(&.kind.== "video")

    templated "user/recommendation_manager"
  end

  # Buttons of the feed. They also work without JavaScript, then `redirect` is set.
  def ajax(env)
    locale = env.get("preferences").as(Preferences).locale
    redirect = env.params.query["redirect"]? != "false"
    referer = get_referer(env, "/feed/recommended")

    if !(user = env.get?("user").try &.as(User))
      return redirect ? env.redirect(referer) : Errors.error_json(403, "No such user")
    end

    begin
      token = env.params.body["csrf_token"]?
      Invidious::Helpers::Tokens.validate_request(token, env.get("sid").as(String), env.request, HMAC_KEY, locale)
      update(env.params, user)
    rescue ex
      return redirect ? Errors.error_template(400, ex) : Errors.error_json(400, ex)
    end

    return env.redirect referer if redirect

    env.response.content_type = "application/json"
    "{}"
  end

  private def update(params, user)
    database = Database::Recommendations
    id = params.query["id"]?.presence

    action = params.query["action"]? || ""

    case action
    when "shown"
      ids = (params.body["ids"]? || "").split(',').select { |video_id| validate_video_id(video_id) }
      database.add_impressions(user, ids.first(MAX_ITEMS_PER_PAGE)) if !ids.empty?
    when "hide_video", "hide_channel"
      raise InfoException.new("Invalid parameters.") if !id

      feedback = Database::Recommendations::Feedback.new(
        kind: action.lchop("hide_"),
        id: id,
        title: params.body[action == "hide_channel" ? "author" : "title"]?.presence.try(&.[0, 200]) || id,
        ucid: params.body["ucid"]? || "",
        seed: params.body["seed"]?.presence,
      )
      database.insert_feedback(user, feedback)
    when "show_video", "show_channel"
      raise InfoException.new("Invalid parameters.") if !id

      database.delete_feedback(user, action.lchop("show_"), id)
    else
      raise InfoException.new("Unsupported action #{action}")
    end
  end
end
