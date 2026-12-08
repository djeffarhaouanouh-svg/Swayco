-- 0115_blocked_and_discover_stamp_indexes.sql
-- Two indexes found by the 2026-12-08 performance audit, for queries that run
-- on every screen open and currently have no index that fits them.
--
-- NOT APPLIED by writing this file. Like 0040, read this before applying:
--   * Everything is `if not exists`: re-running is a no-op.
--   * The repo's migrations do not describe the live schema exactly (see
--     supabase/README.md). Run the diagnostic at the bottom FIRST; if an index
--     with the same leading column already exists, skip that statement.
--   * A plain `create index` takes a write lock for the build. Fine while the
--     tables are small; on a large table, run it by hand as
--     `create index concurrently if not exists ...` outside a transaction.

-- ── blocked_users : "who has blocked ME" ────────────────────────────────────
-- public.my_blockers() runs
--     select blocker from blocked_users where blocked = auth.uid()
-- and the app calls it every time a chat thread opens, every time a profile
-- opens, and on every reload of the conversation list. The table's only index
-- is its primary key (blocker, blocked): its leading column is `blocker`, so a
-- lookup by `blocked` cannot use it and reads the whole table each time. The
-- Discover feed function filters on `blocked` the same way.
create index if not exists blocked_users_blocked_idx
  on public.blocked_users (blocked);

-- ── messages : my Discover intros and photo reactions ───────────────────────
-- Discover asks, each time it opens, for the messages I sent FROM a Discover
-- card (ChatApi.fetchMyMessagedPhotos / fetchMyDiscoverMessagedPeers /
-- fetchMyHeartedItems):
--     where sender = ? and discover_photo <> ''
-- messages_sender_created_idx finds my messages, then every one of them is
-- read to test discover_photo — all the messages I ever sent, to keep the
-- handful that carry a stamp. A partial index holds only those rows, so it
-- stays tiny and the query touches nothing else.
create index if not exists messages_sender_discover_idx
  on public.messages (sender)
  where discover_photo <> '';

-- ── Diagnostic ──────────────────────────────────────────────────────────────
-- Before applying — what already exists:
--
--   select tablename, indexname, indexdef
--     from pg_indexes
--    where schemaname = 'public'
--      and tablename in ('blocked_users', 'messages')
--    order by tablename, indexname;
--
-- After applying — both should show an Index (Only) Scan, not a Seq Scan
-- (replace the uuid with a real account id):
--
--   explain analyze
--   select blocker from public.blocked_users
--    where blocked = '00000000-0000-0000-0000-000000000000';
--
--   explain analyze
--   select discover_photo, recipient, body from public.messages
--    where sender = '00000000-0000-0000-0000-000000000000'
--      and discover_photo <> '';
