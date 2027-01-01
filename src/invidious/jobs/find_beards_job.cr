# Looks for beards on the thumbnails of all videos that could be recommended, so that nobody has
# to wait for it. The first time takes about an hour, later there are only some new videos.
# The job only runs if there's a detector, see `Config#beard_detector_url`.
class Invidious::Jobs::FindBeardsJob < Invidious::Jobs::BaseJob
  # The detector starts at the same time, and it's not as fast as Invidious
  private PAUSE_AT_START      = 30.seconds
  private PAUSE_WITHOUT_WORK  = 2.minutes
  private PAUSE_AFTER_ERRORS  = 10.minutes
  private MAX_ERRORS_IN_A_ROW = 3

  def begin
    sleep PAUSE_AT_START

    loop do
      ids = Database::Recommendations.select_unchecked(Recommendations::Engine::MIN_LENGTH, limit: 100)
      LOGGER.debug("FindBeardsJob: #{ids.size} thumbnails to check")

      if !check(ids)
        LOGGER.warn("FindBeardsJob: too many errors, next try in #{PAUSE_AFTER_ERRORS.total_minutes.to_i} minutes")
        sleep PAUSE_AFTER_ERRORS
      elsif ids.empty?
        sleep PAUSE_WITHOUT_WORK
      end
    rescue ex
      LOGGER.error("FindBeardsJob: #{ex.message}")
      sleep PAUSE_AFTER_ERRORS
    end
  end

  # Returns false if YouTube or the detector has a problem
  private def check(ids) : Bool
    errors_in_a_row = 0

    ids.each do |id|
      Recommendations::BeardDetector.check(id)
      errors_in_a_row = 0
    rescue ex
      LOGGER.info("FindBeardsJob: #{id}: #{ex.message}")
      errors_in_a_row += 1
      return false if errors_in_a_row == MAX_ERRORS_IN_A_ROW
    end

    return true
  end
end
