require "./base.cr"

#
# This module contains functions related to the tables "related_videos", "thumbnail_beards",
# "recommendation_feedback" and "recommendation_impressions".
#
module Invidious::Database::Recommendations
  extend self

  # These tables are only added next to the original ones (nothing is changed there),
  # so it's always possible to go back to an Invidious without recommendations.
  def create_tables
    PG_DB.using_connection do |conn|
      conn.as(PG::Connection).exec_all(File.read("config/sql/recommendations.sql"))
    end
  end

  # -------------------
  #  Related videos
  # -------------------

  record RelatedRow, id : String, title : String, related : String do
    include DB::Serializable
  end

  # An empty list doesn't replace a good one: the video was deleted, but it still says something
  # about the user. `min_age` protects the database if the same video is opened very often.
  def upsert_related(id : String, title : String, ucid : String, related : String, min_age : Time::Span = Time::Span.zero)
    request = <<-SQL
      INSERT INTO related_videos (id, title, ucid, related, updated)
      VALUES ($1, $2, $3, $4, now())
      ON CONFLICT (id) DO UPDATE
      SET title = coalesce(nullif($2, ''), related_videos.title),
          ucid = coalesce(nullif($3, ''), related_videos.ucid),
          related = CASE WHEN $4 = '[]' THEN related_videos.related ELSE $4 END,
          updated = now()
      WHERE related_videos.updated < $5
      SQL

    PG_DB.exec(request, id, title, ucid, related, Time.utc - min_age)
  end

  def select_related(ids : Array(String)) : Array(RelatedRow)
    request = <<-SQL
      SELECT id, title, related FROM related_videos
      WHERE id = ANY($1) AND related <> '[]'
      SQL

    return PG_DB.query_all(request, ids, as: RelatedRow)
  end

  # Always the same choice for the same `salt`
  def select_random_related(ids : Array(String), salt : String, limit : Int) : Array(RelatedRow)
    request = <<-SQL
      SELECT id, title, related FROM related_videos
      WHERE id = ANY($1) AND related <> '[]'
      ORDER BY md5(id || $2)
      LIMIT $3
      SQL

    return PG_DB.query_all(request, ids, salt, limit, as: RelatedRow)
  end

  def count_related(ids : Array(String)) : Int64
    return PG_DB.query_one("SELECT count(*) FROM related_videos WHERE id = ANY($1)", ids, as: Int64)
  end

  # -------------------
  #  Work for the job
  # -------------------

  # Watched videos whose related videos are missing or outdated, the most important ones first
  def select_outdated(recent : Int, limit : Int) : Array(String)
    request = <<-SQL
      WITH recent AS (
        SELECT w.id, min(cardinality(u.watched) - w.position) AS age
        FROM users u, unnest(u.watched) WITH ORDINALITY AS w (id, position)
        WHERE cardinality(u.watched) - w.position < $1 AND #{ENABLED}
        GROUP BY w.id
      )
      SELECT recent.id FROM recent
      LEFT JOIN related_videos r ON r.id = recent.id
      WHERE r.id IS NULL
        OR r.updated < now() - CASE WHEN recent.age < 50 THEN interval '3 days' ELSE interval '14 days' END
      ORDER BY r.id IS NOT NULL, recent.age
      LIMIT $2
      SQL

    return PG_DB.query_all(request, recent, limit, as: String)
  end

  # A random video that was watched a long time ago, until `enough` of them are known for each user
  def select_old_unknown(recent : Int, enough : Int) : String?
    request = <<-SQL
      WITH learning AS MATERIALIZED (
        SELECT u.watched FROM users u
        WHERE #{ENABLED}
          AND (SELECT count(*) FROM unnest(u.watched) AS w (id) JOIN related_videos USING (id)) < $1::int + $2::int
      )
      SELECT w.id
      FROM learning, unnest(learning.watched) WITH ORDINALITY AS w (id, position)
      LEFT JOIN related_videos r ON r.id = w.id
      WHERE cardinality(learning.watched) - w.position >= $1 AND r.id IS NULL
      ORDER BY random()
      LIMIT 1
      SQL

    return PG_DB.query_one?(request, recent, enough, as: String)
  end

  def delete_expired
    PG_DB.exec("DELETE FROM related_videos WHERE updated < now() - interval '90 days'")
    PG_DB.exec("DELETE FROM thumbnail_beards WHERE updated < now() - interval '90 days'")
    PG_DB.exec("DELETE FROM recommendation_impressions WHERE updated < now() - interval '60 days'")
  end

  # Users who did not switch the recommendations off
  private ENABLED = "coalesce(u.preferences::json ->> 'recommendations', 'true') = 'true'"

  # -------------------
  #  Beards
  # -------------------

  # Videos that could be recommended, but nobody has looked for a beard on their thumbnail yet.
  # New uploads and the videos that are in most lists come first. Old results are checked again
  # at the end, because the thumbnail could have changed.
  def select_unchecked(min_length : Int, limit : Int) : Array(String)
    request = <<-SQL
      WITH candidates AS (
        SELECT item ->> 'id' AS id, false AS upload
        FROM related_videos, json_array_elements(related::json) AS item
        WHERE (item ->> 'length_seconds')::int >= $1
        UNION ALL
        SELECT id, true FROM channel_videos
        WHERE length_seconds >= $1 AND published > now() - interval '14 days'
      )
      SELECT c.id FROM candidates c
      LEFT JOIN thumbnail_beards b ON b.id = c.id
      WHERE b.id IS NULL OR b.updated < now() - interval '60 days'
      GROUP BY c.id, b.id
      ORDER BY b.id IS NOT NULL, bool_or(c.upload) DESC, count(*) DESC
      LIMIT $2
      SQL

    return PG_DB.query_all(request, min_length, limit, as: String)
  end

  def upsert_beard(id : String, probability : Float64?)
    request = <<-SQL
      INSERT INTO thumbnail_beards (id, probability, updated)
      VALUES ($1, $2, now())
      ON CONFLICT (id) DO UPDATE SET probability = $2, updated = now()
      SQL

    PG_DB.exec(request, id, probability)
  end

  def select_beardless(min_probability : Float64) : Array(String)
    return PG_DB.query_all("SELECT id FROM thumbnail_beards WHERE probability < $1", min_probability, as: String)
  end

  # -------------------
  #  Channels
  # -------------------

  # How often every channel was watched. A video counts half as much after 250 other videos.
  def select_channel_views(newest_first : Array(String)) : Hash(String, Float64)
    request = <<-SQL
      SELECT coalesce(nullif(r.ucid, ''), cv.ucid) AS channel, sum(0.5 ^ (w.position / 250.0))::float8
      FROM unnest($1::text[]) WITH ORDINALITY AS w (id, position)
      LEFT JOIN related_videos r ON r.id = w.id
      LEFT JOIN channel_videos cv ON cv.id = w.id
      WHERE coalesce(nullif(r.ucid, ''), cv.ucid) IS NOT NULL
      GROUP BY channel
      SQL

    return PG_DB.query_all(request, newest_first, as: {String, Float64}).to_h
  end

  # Number of uploads per channel, and how many of them were watched. The videos of the last
  # day are not counted, because the user had no time to watch them. Videos without a length
  # are Shorts and livestreams.
  def select_upload_counts(ucids : Array(String), watched : Array(String), min_length : Int) : Array({String, Int64, Int64})
    request = <<-SQL
      SELECT cv.ucid, count(*), count(w.id)
      FROM channel_videos cv
      LEFT JOIN unnest($2::text[]) AS w (id) ON w.id = cv.id
      WHERE cv.ucid = ANY($1) AND cv.length_seconds >= $3
        AND cv.published BETWEEN now() - interval '120 days' AND now() - interval '1 day'
      GROUP BY cv.ucid
      SQL

    return PG_DB.query_all(request, ucids, watched, min_length, as: {String, Int64, Int64})
  end

  def select_new_uploads(ucids : Array(String), min_length : Int) : Array(ChannelVideo)
    request = <<-SQL
      SELECT * FROM channel_videos
      WHERE ucid = ANY($1) AND length_seconds >= $2 AND NOT coalesce(live_now, false)
        AND published BETWEEN now() - interval '14 days' AND now()
      SQL

    return PG_DB.query_all(request, ucids, min_length, as: ChannelVideo)
  end

  # -------------------
  #  Feedback
  # -------------------

  record Feedback, kind : String, id : String, title : String, ucid : String, seed : String? do
    include DB::Serializable
  end

  def insert_feedback(user : User, feedback : Feedback)
    request = <<-SQL
      INSERT INTO recommendation_feedback (email, kind, id, title, ucid, seed, created)
      VALUES ($1, $2, $3, $4, $5, $6, now())
      ON CONFLICT DO NOTHING
      SQL

    PG_DB.exec(request, user.email, feedback.kind, feedback.id, feedback.title, feedback.ucid, feedback.seed)
  end

  def delete_feedback(user : User, kind : String, id : String)
    PG_DB.exec("DELETE FROM recommendation_feedback WHERE email = $1 AND kind = $2 AND id = $3", user.email, kind, id)
  end

  def select_feedback(user : User) : Array(Feedback)
    request = <<-SQL
      SELECT kind, id, title, ucid, seed FROM recommendation_feedback
      WHERE email = $1
      ORDER BY created DESC
      SQL

    return PG_DB.query_all(request, user.email, as: Feedback)
  end

  # -------------------
  #  Impressions
  # -------------------

  def add_impressions(user : User, ids : Array(String))
    request = <<-SQL
      INSERT INTO recommendation_impressions (email, id, shown, updated)
      SELECT $1, v.id, 1, now() FROM unnest($2::text[]) AS v (id)
      ON CONFLICT (email, id) DO UPDATE
      SET shown = recommendation_impressions.shown + 1, updated = now()
      SQL

    PG_DB.exec(request, user.email, ids.uniq)
  end

  # After 10 days, an impression only counts half as much
  def select_impressions(user : User) : Hash(String, Float64)
    request = <<-SQL
      SELECT id, (shown * 0.5 ^ (extract(epoch FROM now() - updated) / 86400 / 10))::float8
      FROM recommendation_impressions
      WHERE email = $1
      SQL

    return PG_DB.query_all(request, user.email, as: {String, Float64}).to_h
  end

  def clear_impressions(user : User)
    PG_DB.exec("DELETE FROM recommendation_impressions WHERE email = $1", user.email)
  end
end
