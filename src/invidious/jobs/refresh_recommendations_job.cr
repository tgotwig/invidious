# Learns which videos YouTube shows next to the watched videos. It works slowly, so YouTube
# has no reason to block us: the first time takes about 15 minutes for each user, later it's
# only a few requests per hour.
class Invidious::Jobs::RefreshRecommendationsJob < Invidious::Jobs::BaseJob
  private PAUSE_BETWEEN_REQUESTS = 3.seconds
  private PAUSE_WITHOUT_WORK     = 2.minutes
  private PAUSE_AFTER_ERRORS     = 30.minutes
  private MAX_ERRORS             = 3

  # Number of older videos that are learned, for the recommendations from old interests
  private OLDER_VIDEOS = 500

  def begin
    last_cleanup = Time::UNIX_EPOCH

    loop do
      if Time.utc - last_cleanup > 1.day
        Database::Recommendations.delete_expired
        last_cleanup = Time.utc
      end

      videos = Database::Recommendations.select_outdated(Recommendations::Feed::RECENT, limit: 20)
      LOGGER.debug("RefreshRecommendationsJob: #{videos.size} videos to learn")
      healthy = learn(videos)

      # One older video each time that there's nothing else to do
      if videos.empty? && (older = Database::Recommendations.select_old_unknown(Recommendations::Feed::RECENT, OLDER_VIDEOS))
        healthy = learn([older])
      end

      if !healthy
        LOGGER.warn("RefreshRecommendationsJob: too many errors, next try in #{PAUSE_AFTER_ERRORS.total_minutes.to_i} minutes")
        sleep PAUSE_AFTER_ERRORS
      elsif videos.empty?
        sleep PAUSE_WITHOUT_WORK
      end
    rescue ex
      LOGGER.error("RefreshRecommendationsJob: #{ex.message}")
      sleep PAUSE_AFTER_ERRORS
    end
  end

  # Returns false if YouTube (or the connection) has a problem
  private def learn(videos) : Bool
    failed = [] of String

    videos.each do |id|
      begin
        Recommendations::Learner.fetch(id)
      rescue ex
        LOGGER.info("RefreshRecommendationsJob: #{id}: #{ex.message}")
        failed << id
        return false if failed.size == MAX_ERRORS
      end

      sleep PAUSE_BETWEEN_REQUESTS
    end

    # The other videos worked, so it's a problem of these videos
    failed.each { |id| Recommendations::Learner.skip(id) } if failed.size < videos.size
    return true
  end
end
