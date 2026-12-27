DROP POLICY IF EXISTS videos_select_authed ON public.videos;
CREATE POLICY videos_select_by_plan ON public.videos
  FOR SELECT TO authenticated
  USING (
    category IN ('10_min_morning', '10_min_morning_extra')
    OR (SELECT EXISTS (
      SELECT 1
      FROM public.subscriptions s
      JOIN public.plans p ON p.id = s.plan_id
      WHERE s.user_id = (SELECT auth.uid())
        AND s.status IN ('active', 'trialing')
        AND p.type <> 'mornings'
    ))
  );

DROP POLICY IF EXISTS pe_select_authed ON public.program_exercises;
CREATE POLICY pe_select_assigned ON public.program_exercises
  FOR SELECT TO authenticated
  USING (
    program_id IN (
      SELECT pa.program_id
      FROM public.program_assignments pa
      WHERE pa.user_id = (SELECT auth.uid()) AND pa.active
    )
  );

CREATE INDEX IF NOT EXISTS program_assignments_user_program_idx
  ON public.program_assignments (user_id, program_id);
CREATE INDEX IF NOT EXISTS subscriptions_user_id_idx
  ON public.subscriptions (user_id);