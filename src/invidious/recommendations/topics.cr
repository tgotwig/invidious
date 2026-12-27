module Invidious::Recommendations
  # `term` is the normalized form of `name`, e.g "star trek" and "Star Trek"
  record Topic, name : String, term : String do
    def includes?(video : RelatedVideo) : Bool
      Topics.terms(video.title).includes?(term)
    end
  end

  # Finds out what the recommendations are about, e.g "Star Trek" or "Baking".
  #
  # A topic is a word (or two) from the titles. To tell topics apart from filler words
  # ("learn", "world"), this module checks which videos YouTube shows next to each other:
  # videos about Star Trek are in the same lists, videos with "learn" are everywhere.
  module Topics
    extend self

    # A topic needs this number of recommended videos, channels and watched videos
    private MIN_VIDEOS   = 4
    private MIN_CHANNELS = 3
    private MIN_WATCHED  = 2

    # Videos that are in more than 5 % of the lists say nothing about a topic
    private COMMON_SHARE = 0.05

    # "electric cars" says more than "electric"
    private TWO_WORDS_BONUS = 1.35

    # `lift`: how much more often than by chance two videos of the term are in the same list.
    # `together`: share of the videos that are in a list with at least one other of them.
    private record Quality, lift : Float64, together : Float64

    # Two words are more precise than one, so the limits are lower
    private MIN_QUALITY           = Quality.new(lift: 12.0, together: 0.8)
    private MIN_QUALITY_TWO_WORDS = Quality.new(lift: 10.0, together: 0.7)

    private WORD = /[\p{L}\p{N}](?:[\p{L}\p{N}'’+#.]*[\p{L}\p{N}+#])?/

    # Only the most common words of the languages with the most videos, the rest is
    # sorted out by the numbers above.
    private STOP_WORDS = %w[
      a about after again all also always am an and any are as at back be been before being best better
      big but by can could course day days did do does doing don don't down each episode ep every everything
      explained first for from full get getting go going good got guide had has have he her here here's his
      hour hours how i i'm if in into is isn't it it's its just know last least let let's like live long
      made make makes making many me min minutes month months more most much my need never new next no
      not now of off official ok old on one only or other our out over own part really review right
      said same say see she should so some still such take than that that's the their them then
      there these they thing things this those three time times to today too top tutorial two under
      until up us use used using ve very video videos vs want was way ways we week weeks well were
      what what's when where which while who why will with without won't work works year years yes
      yet you you're your
      aber alle alles als am an auch auf aus bei bin bis bist da das dass dein deine dem den der des
      deutsch dich die dies diese dieser dieses dir doch du durch ein eine einem einen einer eines er
      es euch euer folge für ganz ganze gegen geht gibt gut haben hat hier ich ihr im immer ins ist
      ja jahr jahre jetzt kann kein keine können macht man mehr mein meine mit muss nach neu neue neuen
      neuer neues nicht nichts noch nur oder ohne richtig schon sehr sein seine sich sie sind so soll
      teil über um und uns unser unter vom von vor war warum was welche wenn wer werden wie wieder
      wir wird wirklich wo wurde zu zum zur zwischen
      al che com como con da dans de del della des di do du e el elle em en est et fait gli il je la las
      le les lo los mais mas mi não ne non nous os où par para pas per plus por pour pourquoi qu que
      qui sa se ses si sin son sono sont su sur um uma un una une uno vous y à é
    ].to_set

    def find(profile : Profile, recommendations : Array(Recommendation), limit : Int = 10) : Array(Topic)
      watched = profile.recent.flat_map { |seed| terms(seed.title).to_a }.tally

      videos_by_term = Hash(String, Array(RelatedVideo)).new { |hash, term| hash[term] = [] of RelatedVideo }
      recommendations.each do |item|
        terms(item.video.title).each { |term| videos_by_term[term] << item.video }
      end
      videos_by_term.select! do |term, videos|
        videos.size >= MIN_VIDEOS && (watched[term]? || 0) >= MIN_WATCHED && videos.uniq(&.channel).size >= MIN_CHANNELS
      end

      qualities = measure(videos_by_term.keys, profile.recent)
      left = qualities.compact_map { |term, quality| term if topic?(term, quality) }

      # Take the best topic, then the best one for the videos that are left, and so on
      topics = [] of Topic
      weights = recommendations.each_with_index.map { |item, index| {item.video.id, 0.5 ** (index / 100)} }.to_h
      covered = Set(String).new

      while topics.size < limit && !left.empty?
        score, best = left.max_of do |term|
          videos = videos_by_term[term].reject { |video| covered.includes?(video.id) }
          score = videos.size < MIN_VIDEOS ? 0.0 : videos.sum { |video| weights[video.id] } * Math.log(1 + watched[term])
          {two_words?(term) ? score * TWO_WORDS_BONUS : score, term}
        end
        break if score == 0

        left.delete(best)
        covered.concat(videos_by_term[best].map(&.id))
        topics << Topic.new(display_name(best, videos_by_term[best]), best)
      end

      return topics
    end

    # All words, and pairs of two words, that can be a topic
    def terms(title : String) : Set(String)
      words = title.downcase.scan(WORD).map(&.[0].gsub('’', '\''))
      terms = Set(String).new

      words.each_with_index do |word, index|
        next if !topic_word?(word)
        terms << word if word.size > 1

        if (follower = words[index + 1]?) && !STOP_WORDS.includes?(follower)
          terms << "#{word} #{follower}"
        end
      end

      return terms
    end

    private def topic_word?(word) : Bool
      !STOP_WORDS.includes?(word) && !word.to_f?
    end

    private def two_words?(term) : Bool
      term.includes?(' ')
    end

    private def topic?(term, quality) : Bool
      limit = two_words?(term) ? MIN_QUALITY_TWO_WORDS : MIN_QUALITY
      return quality.lift >= limit.lift && quality.together >= limit.together
    end

    # Checks which videos are in the same lists, see the comment at the top
    private def measure(wanted, seeds) : Hash(String, Quality)
      lists = Hash(String, Set(Int32)).new { |hash, id| hash[id] = Set(Int32).new }
      titles = {} of String => String

      seeds.each_with_index do |seed, index|
        lists[seed.id] << index
        titles[seed.id] = seed.title
        seed.related.each do |video|
          lists[video.id] << index
          titles[video.id] = video.title
        end
      end

      max_lists = Math.max(seeds.size * COMMON_SHARE, 3)
      lists.reject! { |_, indexes| indexes.size > max_lists }

      ids_by_term = wanted.to_h { |term| {term, [] of String} }
      lists.each_key do |id|
        terms(titles[id]).each { |term| ids_by_term[term]?.try &.push(id) }
      end

      chance = same_list_share(lists.keys, lists)

      return ids_by_term.transform_values do |ids|
        next Quality.new(0.0, 0.0) if ids.size < MIN_VIDEOS

        sizes = ids.flat_map { |id| lists[id].to_a }.tally
        together = ids.count { |id| lists[id].any? { |list| sizes[list] > 1 } }
        Quality.new(same_list_share(ids, lists) / chance, together / ids.size)
      end
    end

    # Takes all possible pairs of two videos: how many of them are in the same list?
    private def same_list_share(ids, lists) : Float64
      pairs = ids.flat_map { |id| lists[id].to_a }.tally.each_value.sum { |count| count * (count - 1) / 2 }
      return pairs / (ids.size * (ids.size - 1) / 2)
    end

    # The word in front often belongs to the name: "Trek" is "Star Trek". But the topic
    # "Chess" doesn't get the name "Chess Openings", because that's only a part of it.
    private def display_name(term, videos) : String
      longer = videos.flat_map { |video| terms(video.title).select(&.ends_with?(" #{term}")) }
      name, count = longer.tally.max_by? { |_, count| count } || {term, 0}

      return spelling(count >= videos.size * 0.4 ? name : term, videos)
    end

    # The most common spelling in the titles, but not "STAR TREK" if somebody doesn't shout
    private def spelling(term, videos) : String
      words = term.split(' ').map { |word| Regex.escape(word).gsub("'", "['’]") }
      pattern = Regex.new("(?<![\\p{L}\\p{N}])#{words.join("[^\\p{L}\\p{N}]+")}(?![\\p{L}\\p{N}])", :ignore_case)
      names = videos.compact_map { |video| video.title.match(pattern).try &.[0].gsub(/[^\p{L}\p{N}'’+#.]+/, " ") }

      best = names.tally.max_by? do |name, count|
        shouted = name.size > 4 && name == name.upcase
        {shouted || name == name.downcase ? 0 : 1, count}
      end
      return best.try(&.[0]) || term
    end
  end
end
