-- Removing a friend who had just been banned, or whose age group had changed, answered yes and
-- removed nothing: the API can only remove rows the caller may read, and that friendship is hidden.
-- Either person's own friendship can now be reached by that one kind of request. Reading still hides it.
-- The API sets request.method; where it is not set, nothing more is visible.
alter policy read on public.friendships using (
  (user_low = (select auth.uid()) and user_high in (select private.readable_ids()))
  or (user_high = (select auth.uid()) and user_low in (select private.readable_ids()))
  or ((select auth.uid()) in (user_low, user_high)
    and (select current_setting('request.method', true)) = 'DELETE'));
