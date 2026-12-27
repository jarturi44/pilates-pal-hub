-- ---------- helpers ----------
CREATE OR REPLACE FUNCTION public.caller_has_active_plan()
RETURNS boolean LANGUAGE sql STABLE SET search_path = public AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.subscriptions s
    WHERE s.user_id = auth.uid()
      AND s.status IN ('active','trialing','past_due')
      AND NOT s.access_suspended
  )
$$;

CREATE OR REPLACE FUNCTION public.caller_has_full_plan()
RETURNS boolean LANGUAGE sql STABLE SET search_path = public AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.subscriptions s
    JOIN public.plans p ON p.id = s.plan_id
    WHERE s.user_id = auth.uid()
      AND s.status IN ('active','trialing','past_due')
      AND NOT s.access_suspended
      AND p.type <> 'mornings'
  )
$$;

CREATE OR REPLACE FUNCTION public.has_role(_user_id uuid, _role app_role)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public' AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.user_roles
    WHERE user_id = _user_id AND role = _role
  )
  AND (
    _user_id = auth.uid()
    OR coalesce(nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'role', '') NOT IN ('anon','authenticated')
    OR EXISTS (SELECT 1 FROM public.user_roles WHERE user_id = auth.uid() AND role = 'admin')
  )
$$;

CREATE OR REPLACE FUNCTION public.is_privileged_writer()
RETURNS boolean LANGUAGE sql STABLE SET search_path = public AS $$
  SELECT coalesce(nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'role', '') NOT IN ('anon','authenticated')
      OR public.has_role(auth.uid(), 'admin'::app_role)
$$;

REVOKE EXECUTE ON FUNCTION public.caller_has_active_plan() FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.caller_has_full_plan() FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.is_privileged_writer() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.caller_has_active_plan() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.caller_has_full_plan() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.is_privileged_writer() TO authenticated, service_role;

-- ---------- read rules ----------
DROP POLICY IF EXISTS videos_select_by_plan ON public.videos;
CREATE POLICY videos_select_by_plan ON public.videos FOR SELECT TO authenticated
  USING (
    (SELECT public.caller_has_full_plan())
    OR (category IN ('10_min_morning','10_min_morning_extra') AND (SELECT public.caller_has_active_plan()))
  );

DROP POLICY IF EXISTS warmup_content_select_active ON public.warmup_content;
CREATE POLICY warmup_content_select_active ON public.warmup_content FOR SELECT TO authenticated
  USING (active = true AND (SELECT public.caller_has_active_plan()));

DROP POLICY IF EXISTS content_select_active ON public.content;
CREATE POLICY content_select_active ON public.content FOR SELECT TO authenticated
  USING (active = true AND (SELECT public.caller_has_active_plan()));

DROP POLICY IF EXISTS ex_select_active ON public.exercises;
CREATE POLICY ex_select_active ON public.exercises FOR SELECT TO authenticated
  USING (active = true AND (SELECT public.caller_has_active_plan()));

DROP POLICY IF EXISTS pr_select_active ON public.programs;
CREATE POLICY pr_select_active ON public.programs FOR SELECT TO authenticated
  USING (active = true AND (SELECT public.caller_has_active_plan()));

DROP POLICY IF EXISTS pe_select_assigned ON public.program_exercises;
CREATE POLICY pe_select_assigned ON public.program_exercises FOR SELECT TO authenticated
  USING (
    (SELECT public.caller_has_active_plan())
    AND program_id IN (
      SELECT pa.program_id
      FROM public.program_assignments pa
      JOIN public.programs p ON p.id = pa.program_id
      WHERE pa.user_id = (SELECT auth.uid()) AND pa.active AND p.active
    )
  );

DROP POLICY IF EXISTS slots_select ON public.slots;
CREATE POLICY slots_select_assigned ON public.slots FOR SELECT TO authenticated
  USING (id IN (SELECT cs.slot_id FROM public.client_slots cs WHERE cs.user_id = (SELECT auth.uid())));
CREATE INDEX IF NOT EXISTS client_slots_user_slot_idx ON public.client_slots (user_id, slot_id);

DROP POLICY IF EXISTS rs_select_authed ON public.reminder_settings;
DROP POLICY IF EXISTS waiver_versions_select_authenticated ON public.waiver_versions;

-- ---------- write rules ----------
DROP POLICY IF EXISTS wv_insert_self ON public.waivers;

DROP POLICY IF EXISTS ef_insert_self ON public.equipment_fulfillment;
CREATE POLICY ef_insert_self ON public.equipment_fulfillment FOR INSERT TO authenticated
  WITH CHECK ((SELECT auth.uid()) = user_id AND (SELECT public.caller_has_full_plan()));

-- ---------- guards on self-edits ----------
CREATE OR REPLACE FUNCTION public.protect_user_intake_fields()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
BEGIN
  IF public.is_privileged_writer() THEN
    RETURN NEW;
  END IF;
  IF NEW.intake_paid_at IS DISTINCT FROM OLD.intake_paid_at
     OR NEW.intake_completed_at IS DISTINCT FROM OLD.intake_completed_at
     OR NEW.onboarding_complete IS DISTINCT FROM OLD.onboarding_complete
     OR NEW.role IS DISTINCT FROM OLD.role
     OR NEW.created_at IS DISTINCT FROM OLD.created_at
     OR NEW.id IS DISTINCT FROM OLD.id
  THEN
    RAISE EXCEPTION 'Not allowed to modify protected account fields';
  END IF;
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.guard_intake_forms()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
BEGIN
  IF public.is_privileged_writer() THEN RETURN NEW; END IF;
  IF TG_OP = 'INSERT' THEN
    NEW.submitted_at := now();
  ELSE
    NEW.submitted_at := OLD.submitted_at;
    NEW.user_id := OLD.user_id;
  END IF;
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.guard_equipment_fulfillment()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
BEGIN
  IF public.is_privileged_writer() THEN RETURN NEW; END IF;
  IF TG_OP = 'INSERT' THEN
    NEW.status := 'pending';
    NEW.shipped_at := NULL;
    NEW.created_at := now();
  ELSE
    NEW.status := OLD.status;
    NEW.shipped_at := OLD.shipped_at;
    NEW.created_at := OLD.created_at;
    NEW.user_id := OLD.user_id;
  END IF;
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.guard_notifications()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
BEGIN
  IF public.is_privileged_writer() THEN RETURN NEW; END IF;
  NEW.user_id := OLD.user_id;
  NEW.type := OLD.type;
  NEW.title := OLD.title;
  NEW.message := OLD.message;
  NEW.link := OLD.link;
  NEW.created_at := OLD.created_at;
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.guard_onboarding_progress()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE
  v_old_waiver timestamptz;
  v_old_shipping timestamptz;
BEGIN
  IF public.is_privileged_writer() THEN RETURN NEW; END IF;

  IF TG_OP = 'INSERT' THEN
    NEW.created_at := now();
  ELSE
    NEW.user_id := OLD.user_id;
    NEW.created_at := OLD.created_at;
    v_old_waiver := OLD.waiver_completed_at;
    v_old_shipping := OLD.shipping_completed_at;
  END IF;

  IF NEW.waiver_completed_at IS NOT NULL THEN
    IF v_old_waiver IS NOT NULL THEN
      NEW.waiver_completed_at := v_old_waiver;
    ELSE
      IF NOT EXISTS (
        SELECT 1 FROM public.waiver_completions wc
        JOIN public.users u ON lower(u.email) = lower(wc.email)
        WHERE u.id = NEW.user_id
      ) AND NOT EXISTS (
        SELECT 1 FROM public.waivers w WHERE w.user_id = NEW.user_id
      ) THEN
        RAISE EXCEPTION 'We have not received your signed waiver yet. Please submit the waiver form first.';
      END IF;
      NEW.waiver_completed_at := now();
    END IF;
  END IF;

  IF NEW.shipping_completed_at IS NOT NULL THEN
    IF v_old_shipping IS NOT NULL THEN
      NEW.shipping_completed_at := v_old_shipping;
    ELSE
      IF NOT EXISTS (
        SELECT 1 FROM public.equipment_fulfillment ef
        WHERE ef.user_id = NEW.user_id
          AND coalesce(nullif(btrim(ef.street), ''), nullif(btrim(ef.shipping_address), '')) IS NOT NULL
      ) THEN
        RAISE EXCEPTION 'Please save your shipping address first.';
      END IF;
      NEW.shipping_completed_at := now();
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.protect_user_intake_fields() FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.guard_intake_forms() FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.guard_equipment_fulfillment() FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.guard_notifications() FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.guard_onboarding_progress() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_guard_intake_forms ON public.intake_forms;
CREATE TRIGGER trg_guard_intake_forms BEFORE INSERT OR UPDATE ON public.intake_forms
  FOR EACH ROW EXECUTE FUNCTION public.guard_intake_forms();

DROP TRIGGER IF EXISTS trg_guard_equipment_fulfillment ON public.equipment_fulfillment;
CREATE TRIGGER trg_guard_equipment_fulfillment BEFORE INSERT OR UPDATE ON public.equipment_fulfillment
  FOR EACH ROW EXECUTE FUNCTION public.guard_equipment_fulfillment();

DROP TRIGGER IF EXISTS trg_guard_notifications ON public.notifications;
CREATE TRIGGER trg_guard_notifications BEFORE UPDATE ON public.notifications
  FOR EACH ROW EXECUTE FUNCTION public.guard_notifications();

DROP TRIGGER IF EXISTS trg_guard_onboarding_progress ON public.onboarding_progress;
CREATE TRIGGER trg_guard_onboarding_progress BEFORE INSERT OR UPDATE ON public.onboarding_progress
  FOR EACH ROW EXECUTE FUNCTION public.guard_onboarding_progress();