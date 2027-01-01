# Finds out if the thumbnail of a video shows somebody with a beard. The small service in
# `beard-detector` does the work: it gets the picture and answers with a probability.
module Invidious::Recommendations::BeardDetector
  extend self

  # From this probability on, it counts as a beard. The limit is low, because nobody misses
  # a video that was left out by mistake: there are always enough others.
  MIN_PROBABILITY = 0.3

  # A beard is easier to see on the first one, but some videos only have the second one
  private THUMBNAILS = {"hq720.jpg", "hqdefault.jpg"}

  # Saves the result
  def check(id : String)
    thumbnail = fetch_thumbnail(id)
    Database::Recommendations.upsert_beard(id, thumbnail.try { |picture| ask(picture) })
  end

  # Returns nil if the video was deleted
  private def fetch_thumbnail(id) : String?
    THUMBNAILS.each do |name|
      response = get_ytimg_pool("i").client &.get("/vi/#{id}/#{name}")
      return response.body if response.success?
      raise InfoException.new("YouTube answered with #{response.status_code}") if response.status_code != 404
    end
  end

  # Returns nil if the service can't read the picture
  private def ask(picture) : Float64?
    url = URI.parse(CONFIG.beard_detector_url.not_nil!)
    response = make_client(url, use_http_proxy: false, &.post("/", body: picture))
    return if response.status_code == 400
    raise InfoException.new("The detector answered with #{response.status_code}") if !response.success?

    return JSON.parse(response.body)["beard"].as_f
  end
end
