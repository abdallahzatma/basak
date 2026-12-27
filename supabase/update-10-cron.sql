-- كل 5 دقايق: دالة notify بتفحص العطلة و«ما بدأ». بيتطبق مرة بعد update-10.
-- لمشروع تاني غيّر رابط المشروع.
create extension if not exists pg_cron with schema pg_catalog;
create extension if not exists pg_net with schema extensions;
grant usage on schema cron to postgres;
select cron.schedule('basak-line-alerts', '*/5 * * * *', $job$
  select net.http_post(
    url := 'https://koviraxmisupviznehek.supabase.co/functions/v1/notify',
    headers := '{"Content-Type": "application/json"}'::jsonb,
    body := '{"cron": true}'::jsonb,
    timeout_milliseconds := 20000)
$job$);
