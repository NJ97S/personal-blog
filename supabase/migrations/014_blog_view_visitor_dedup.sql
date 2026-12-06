-- 같은 방문자의 블로그 조회수는 경로에 관계없이 4시간 내 중복 제외합니다.
BEGIN;

-- 인덱스 교체 중 조회수 기록과 잠금 승격이 교착되지 않도록 배타 잠금을 먼저 획득합니다.
LOCK TABLE public.blog_views IN ACCESS EXCLUSIVE MODE;

CREATE INDEX blog_views_visitor_dedup ON public.blog_views(visitor_hash, viewed_at DESC);
DROP INDEX public.blog_views_dedup;

CREATE OR REPLACE FUNCTION public.track_blog_view(p_page_path text, p_visitor_hash text)
RETURNS TABLE (today_views bigint, total_views bigint)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
BEGIN
  IF p_page_path IS NULL OR length(p_page_path) > 1024
    OR p_page_path !~ '^(/|/search|/(posts|categories|tags)/[^[:cntrl:]?#]+)$'
    OR p_visitor_hash IS NULL OR p_visitor_hash !~ '^[0-9a-f]{16}$' THEN RETURN; END IF;
  IF NOT EXISTS (SELECT 1 FROM profiles WHERE id = auth.uid() AND is_admin = true) THEN
    PERFORM pg_advisory_xact_lock(hashtextextended(p_visitor_hash, 1));
    IF NOT EXISTS (
      SELECT 1 FROM blog_views WHERE visitor_hash = p_visitor_hash
        AND viewed_at >= now() - interval '4 hours'
    ) THEN
      INSERT INTO blog_views (page_path, visitor_hash) VALUES (p_page_path, p_visitor_hash);
    END IF;
  END IF;
  RETURN QUERY SELECT
    count(*) FILTER (WHERE viewed_at >= (date_trunc('day', now() AT TIME ZONE 'Asia/Seoul') AT TIME ZONE 'Asia/Seoul')),
    count(*) + coalesce((SELECT view_count FROM public.blog_view_baseline WHERE id = true), 0)
  FROM blog_views;
END;
$$;
REVOKE ALL ON FUNCTION public.track_blog_view(text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.track_blog_view(text, text) TO anon, authenticated;

COMMIT;
