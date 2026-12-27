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
end
