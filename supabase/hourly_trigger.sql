-- Hourly collection, started by Supabase instead of GitHub's own timer
-- (GitHub's `schedule:` trigger never fired for this repository).
--
-- Every hour at :37, Supabase's scheduler (pg_cron) asks GitHub to run the
-- Collect workflow (pg_net, an HTTPS request). The GitHub token lives in
-- Supabase Vault, encrypted; it never appears in this file.
--
-- Before running this, once:
--   1. GitHub: create a fine-grained token for this repository only, with
--      "Actions: Read and write" (supabase/README.md has the clicks).
--   2. Supabase dashboard -> Integrations -> Vault -> Add new secret:
--      name  github_collect_token, value  the token.
-- Then paste this whole file into the SQL editor and run it. Safe to run
-- again (for example after replacing an expired token in Vault).

create extension if not exists pg_cron;
create extension if not exists pg_net with schema extensions;

-- Not in `public`, so the app's API can never call it.
create schema if not exists private;
revoke all on schema private from public;

create or replace function private.start_collect()
returns bigint
language sql
as $$
    select net.http_post(
        url := 'https://api.github.com/repos/seenu08102006-hue/Student-information-app/actions/workflows/collect.yml/dispatches',
        headers := jsonb_build_object(
            'Authorization', 'Bearer ' || (
                select decrypted_secret from vault.decrypted_secrets
                where name = 'github_collect_token'),
            'Accept', 'application/vnd.github+json',
            'Content-Type', 'application/json',
            'User-Agent', 'studentsphere-hourly',
            'X-GitHub-Api-Version', '2022-11-28'),
        body := '{"ref": "main"}'::jsonb
    )
$$;
revoke all on function private.start_collect() from public;

-- Every hour at :37 (same name = replaces an earlier schedule).
select cron.schedule('studentsphere-hourly-collect', '37 * * * *', 'select private.start_collect()');

-- Start one run now, to prove the token works: a new "Collect" run should
-- appear on GitHub's Actions page within a minute.
select private.start_collect();

-- To check later:
--   select status, return_message, start_time from cron.job_run_details
--     order by start_time desc limit 5;
--   select status_code, content, created from net._http_response
--     order by created desc limit 5;      -- 204 = GitHub accepted it
-- To stop:  select cron.unschedule('studentsphere-hourly-collect');
