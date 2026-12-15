-- New staff roles: clerk, security and cleaner (15 Dec 2026). Safe to run twice.
--
-- Run this file ON ITS OWN first, then 20261215b_support_staff_and_hours.sql: Postgres can't use a new enum value
-- in the same transaction that adds it.
--
-- These are "support staff": they sign in and out, see their own attendance and absences, the school policies,
-- the Learn Centre and their profile. They are deliberately NOT in is_staff(), so they can't read learners,
-- classes, results, money or messages (every existing access rule keeps them out).

alter type public.app_role add value if not exists 'clerk';
alter type public.app_role add value if not exists 'security';
alter type public.app_role add value if not exists 'cleaner';
