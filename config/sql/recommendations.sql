-- Table: public.related_videos
--
-- What YouTube shows next to a watched video. The same for all users.

-- DROP TABLE public.related_videos;

CREATE TABLE IF NOT EXISTS public.related_videos
(
  id text NOT NULL,
  title text NOT NULL,
  ucid text NOT NULL,
  related text NOT NULL,
  updated timestamp with time zone NOT NULL,
  CONSTRAINT related_videos_pkey PRIMARY KEY (id)
);

GRANT ALL ON TABLE public.related_videos TO current_user;

-- Table: public.thumbnail_beards
--
-- Probability that the thumbnail of a video shows somebody with a beard, or null if there is
-- no thumbnail. The same for all users.

-- DROP TABLE public.thumbnail_beards;

CREATE TABLE IF NOT EXISTS public.thumbnail_beards
(
  id text NOT NULL,
  probability real,
  updated timestamp with time zone NOT NULL,
  CONSTRAINT thumbnail_beards_pkey PRIMARY KEY (id)
);

GRANT ALL ON TABLE public.thumbnail_beards TO current_user;

-- Table: public.recommendation_feedback
--
-- "Not interested" (kind "video") and "Don't recommend channel" (kind "channel").
-- "ucid" is the channel of the video, "seed" is the watched video that led to it.

-- DROP TABLE public.recommendation_feedback;

CREATE TABLE IF NOT EXISTS public.recommendation_feedback
(
  email text NOT NULL,
  kind text NOT NULL,
  id text NOT NULL,
  title text NOT NULL,
  ucid text NOT NULL,
  seed text,
  created timestamp with time zone NOT NULL,
  CONSTRAINT recommendation_feedback_pkey PRIMARY KEY (email, kind, id),
  CONSTRAINT recommendation_feedback_email_fkey FOREIGN KEY (email) REFERENCES public.users (email) ON DELETE CASCADE
);

GRANT ALL ON TABLE public.recommendation_feedback TO current_user;

-- Table: public.recommendation_impressions
--
-- How often a video was shown to a user in the recommendations

-- DROP TABLE public.recommendation_impressions;

CREATE TABLE IF NOT EXISTS public.recommendation_impressions
(
  email text NOT NULL,
  id text NOT NULL,
  shown integer NOT NULL,
  updated timestamp with time zone NOT NULL,
  CONSTRAINT recommendation_impressions_pkey PRIMARY KEY (email, id),
  CONSTRAINT recommendation_impressions_email_fkey FOREIGN KEY (email) REFERENCES public.users (email) ON DELETE CASCADE
);

GRANT ALL ON TABLE public.recommendation_impressions TO current_user;
