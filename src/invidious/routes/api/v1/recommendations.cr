module Invidious::Routes::API::V1::Recommendations
  extend self

  private alias Feed = Invidious::Recommendations::Feed

  # GET /api/v1/auth/recommendations
  #
  # Parameters: "page", "max_results" and "filter" ("new-uploads", "new-channels" or the filter
  # of a topic). The answer has the id of the list, send it as "list" to get the next page.
  def feed(env)
    env.response.content_type = "application/json"

    user = env.get("user").as(User)
    preferences = env.get("preferences").as(Preferences)
    params = env.params.query

    if !user.preferences.recommendations
      return Errors.error_json(409, "Recommendations are disabled in preferences.")
    end

    page = params["page"]?.try &.to_i?.try &.clamp(1, 1000) || 1
    max_results = params["max_results"]?.try &.to_i?.try &.clamp(1, MAX_ITEMS_PER_PAGE)
    max_results ||= user.preferences.max_results.clamp(1, MAX_ITEMS_PER_PAGE)

    list = Feed.find(user, params["list"]?) || Feed.create(user)
    items, _ = Feed.page(list, user, params["filter"]?.presence, page, max_results)

    JSON.build do |json|
      json.object do
        json.field "list", list.id
        json.field "topics" do
          json.array do
            list.topics.each do |topic|
              json.object do
                json.field "name", topic.name
                json.field "filter", topic.term
              end
            end
          end
        end
        json.field "videos" do
          json.array do
            items.each do |item|
              item.video.to_search_video.to_json(preferences.locale, json)
            end
          end
        end
      end
    end
  end

  # POST /api/v1/auth/recommendations/shown
  #
  # Videos that were on the screen for a moment. Without a click, they go down in the next list.
  #
  # Body: "videoIds"
  def mark_shown(env)
    user = env.get("user").as(User)

    ids = env.params.json["videoIds"]?.as?(Array(JSON::Any)).try &.compact_map(&.as_s?)
    return Errors.error_json(400, "Invalid videoIds.") if !ids

    ids.select! { |id| validate_video_id(id) }
    Database::Recommendations.add_impressions(user, ids.first(MAX_ITEMS_PER_PAGE))
    env.response.status_code = 204
  end

  # POST /api/v1/auth/recommendations/hidden/:id
  #
  # The user is not interested in this video.
  #
  # Body: "title" and "authorId" of the video, and the "list" that it is from
  def hide_video(env)
    user = env.get("user").as(User)

    id = env.params.url["id"]
    return Errors.error_json(400, InvalidVideoID.new(id)) if !validate_video_id(id)

    title, ucid, list = {"title", "authorId", "list"}.map { |name| env.params.json[name]?.as?(String) }
    # Only the list knows which watched video led to this one
    item = Feed.find(user, list).try &.items.find(&.video.id.== id)

    feedback = Database::Recommendations::Feedback.new(
      kind: "video",
      id: id,
      title: title.presence.try(&.[0, 200]) || id,
      ucid: ucid || "",
      seed: item.try &.seed_id,
    )
    Database::Recommendations.insert_feedback(user, feedback)
    env.response.status_code = 204
  end

  # DELETE /api/v1/auth/recommendations/hidden/:id
  def show_video(env)
    user = env.get("user").as(User)

    Database::Recommendations.delete_feedback(user, "video", env.params.url["id"])
    env.response.status_code = 204
  end
end
