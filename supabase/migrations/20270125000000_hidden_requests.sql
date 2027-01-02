-- The person asked could still read the id of someone requests() hides: banned, reported, or of another
-- age group. The app only ever calls requests(), so nobody reads the table any more.
revoke select on public.friend_requests from authenticated;
drop policy read on public.friend_requests;
