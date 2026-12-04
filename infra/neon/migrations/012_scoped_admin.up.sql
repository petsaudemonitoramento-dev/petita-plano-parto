-- Candidate migration: preserve global admin role; scoped administration is an explicit grant.
BEGIN;
DO $$ BEGIN
 IF current_setting('petita.migration_target',true) IS DISTINCT FROM 'isolated-homologation'
 OR (SELECT array_agg(version ORDER BY version) FROM petita_private.schema_migrations) IS DISTINCT FROM ARRAY[1,2,3,4,5,6,7,8,9,10,11]
 THEN RAISE EXCEPTION 'isolated homologation with exact migrations 001-011 required'; END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='petita_mail_worker') THEN
  CREATE ROLE petita_mail_worker NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOINHERIT NOBYPASSRLS;
 END IF;
 IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname='petita_mail_worker' AND (rolcanlogin OR rolsuper OR rolbypassrls OR rolcreaterole OR rolcreatedb OR rolinherit)) THEN RAISE EXCEPTION 'unsafe worker role'; END IF;
END $$;
SET LOCAL ROLE petita_schema_owner;
CREATE TABLE petita_private.local_admin_grants (
 profile_id uuid PRIMARY KEY REFERENCES petita.profiles(id),
 ubs_code text NOT NULL REFERENCES petita.ubs(code),
 membership_approved_at timestamptz NOT NULL,
 granted_by uuid NOT NULL REFERENCES petita.profiles(id),
 granted_at timestamptz NOT NULL DEFAULT now(),
 active boolean NOT NULL DEFAULT true,
 CHECK(profile_id<>granted_by)
);
CREATE TABLE petita_private.local_admin_events (
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 profile_id uuid NOT NULL REFERENCES petita.profiles(id),
 ubs_code text NOT NULL REFERENCES petita.ubs(code),
 actor_id uuid NOT NULL REFERENCES petita.profiles(id),
 enabled boolean NOT NULL, created_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE petita_private.local_admin_grants ENABLE ROW LEVEL SECURITY;
ALTER TABLE petita_private.local_admin_grants FORCE ROW LEVEL SECURITY;
ALTER TABLE petita_private.local_admin_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE petita_private.local_admin_events FORCE ROW LEVEL SECURITY;
GRANT SELECT,INSERT,UPDATE ON petita_private.local_admin_grants TO petita_authorizer;
GRANT INSERT ON petita_private.local_admin_events TO petita_authorizer;
GRANT USAGE ON SEQUENCE petita_private.local_admin_events_id_seq TO petita_authorizer;
CREATE POLICY local_grant_authorizer ON petita_private.local_admin_grants TO petita_authorizer USING(true) WITH CHECK(true);
CREATE POLICY local_event_authorizer ON petita_private.local_admin_events FOR INSERT TO petita_authorizer WITH CHECK(true);
GRANT SELECT ON petita_private.team_access_requests,petita_private.patient_ubs_requests TO petita_authorizer;
CREATE POLICY scope_team_read ON petita_private.team_access_requests FOR SELECT TO petita_authorizer USING(true);
CREATE POLICY scope_patient_read ON petita_private.patient_ubs_requests FOR SELECT TO petita_authorizer USING(true);
GRANT CREATE ON SCHEMA petita,petita_private TO petita_authorizer;
SET LOCAL ROLE petita_authorizer;
CREATE FUNCTION petita_private.has_local_admin(p_profile uuid,p_ubs text) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
 SELECT EXISTS(SELECT 1 FROM petita_private.local_admin_grants g
 JOIN petita_private.ubs_memberships m ON m.profile_id=g.profile_id AND m.ubs_code=g.ubs_code AND m.approved_at=g.membership_approved_at
 JOIN petita.profiles p ON p.id=g.profile_id JOIN petita.ubs u ON u.code=g.ubs_code
 WHERE g.profile_id=p_profile AND g.ubs_code=p_ubs AND g.active AND m.active AND p.active AND p.role='ubs_team' AND u.active)
$$;
CREATE FUNCTION petita_private.local_admin_ubs() RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
 SELECT g.ubs_code FROM petita_private.local_admin_grants g WHERE g.profile_id=petita_private.actor_id() AND petita_private.has_local_admin(g.profile_id,g.ubs_code)
$$;
CREATE FUNCTION petita_private.can_manage_ubs(p_ubs text) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
 SELECT petita_private.is_admin() OR coalesce(p_ubs=petita_private.local_admin_ubs(),false)
$$;
CREATE FUNCTION petita_private.can_manage_profile(p_id uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
 SELECT petita_private.is_admin() OR EXISTS(
 SELECT 1 FROM petita.profiles p WHERE p.id=p_id AND p.active AND petita_private.local_admin_ubs() IS NOT NULL AND (
 (p.role='patient' AND (p.ubs_code=petita_private.local_admin_ubs() OR (p.ubs_code IS NULL AND EXISTS(SELECT 1 FROM petita_private.patient_ubs_requests r WHERE r.requester_id=p.id AND r.ubs_code=petita_private.local_admin_ubs() AND r.status='pending'))))
 OR (p.role IN ('professional_pending','ubs_team') AND (
 EXISTS(SELECT 1 FROM petita_private.ubs_memberships m WHERE m.profile_id=p.id AND m.active AND m.ubs_code=petita_private.local_admin_ubs())
 OR (NOT EXISTS(SELECT 1 FROM petita_private.ubs_memberships m WHERE m.profile_id=p.id AND m.active) AND EXISTS(SELECT 1 FROM petita_private.team_access_requests r WHERE r.requester_id=p.id AND r.requested_ubs_code=petita_private.local_admin_ubs() AND r.status IN ('pending','approved')))))
 ))
$$;
CREATE FUNCTION petita.admin_scope() RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
 SELECT CASE WHEN petita_private.is_admin() THEN 'global' WHEN petita_private.local_admin_ubs() IS NOT NULL THEN 'local' ELSE 'none' END
$$;
CREATE FUNCTION petita.admin_ubs() RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$ SELECT petita_private.local_admin_ubs() $$;
CREATE FUNCTION petita.set_local_admin(p_profile uuid,p_enabled boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE a uuid:=petita_private.actor_id(); m petita_private.ubs_memberships; unit text;
BEGIN
 IF NOT petita_private.is_admin() OR p_profile IS NULL OR p_enabled IS NULL OR p_profile=a THEN RAISE EXCEPTION 'not_authorized' USING ERRCODE='42501'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('petita.actor:'||p_profile::text,0));
 IF p_enabled THEN
 SELECT m0.* INTO m FROM petita_private.ubs_memberships m0 JOIN petita.profiles p ON p.id=m0.profile_id JOIN petita.ubs u ON u.code=m0.ubs_code
 WHERE m0.profile_id=p_profile AND m0.active AND p.active AND p.role='ubs_team' AND u.active;
 IF NOT FOUND THEN RAISE EXCEPTION 'active professional membership required' USING ERRCODE='42501'; END IF;
 unit:=m.ubs_code;
 INSERT INTO petita_private.local_admin_grants(profile_id,ubs_code,membership_approved_at,granted_by,active)
 VALUES(p_profile,unit,m.approved_at,a,true)
 ON CONFLICT(profile_id) DO UPDATE SET ubs_code=excluded.ubs_code,membership_approved_at=excluded.membership_approved_at,granted_by=a,granted_at=now(),active=true;
 ELSE
 UPDATE petita_private.local_admin_grants SET active=false WHERE profile_id=p_profile AND active RETURNING ubs_code INTO unit;
 IF NOT FOUND THEN RAISE EXCEPTION 'grant unavailable' USING ERRCODE='P0001'; END IF;
 END IF;
 INSERT INTO petita_private.local_admin_events(profile_id,ubs_code,actor_id,enabled) VALUES(p_profile,unit,a,p_enabled);
 RETURN jsonb_build_object('profile_id',p_profile,'ubs_code',unit,'enabled',p_enabled);
END $$;
CREATE FUNCTION petita.list_admin_candidates() RETURNS TABLE(profile_id uuid,display_name text,ubs_code text,ubs_name text,local_admin boolean)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
BEGIN
 IF NOT petita_private.is_admin() THEN RAISE EXCEPTION 'not_authorized' USING ERRCODE='42501'; END IF;
 RETURN QUERY SELECT p.id,p.display_name,m.ubs_code,u.name,petita_private.has_local_admin(p.id,m.ubs_code)
 FROM petita.profiles p JOIN petita_private.ubs_memberships m ON m.profile_id=p.id JOIN petita.ubs u ON u.code=m.ubs_code
 WHERE p.active AND p.role='ubs_team' AND m.active AND u.active ORDER BY u.name,p.display_name,p.id LIMIT 200;
END $$;
REVOKE ALL ON FUNCTION petita.list_admin_candidates() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION petita.list_admin_candidates() TO petita_runtime;
REVOKE ALL ON FUNCTION petita_private.has_local_admin(uuid,text),petita_private.local_admin_ubs(),petita_private.can_manage_ubs(text),petita_private.can_manage_profile(uuid),petita.admin_scope(),petita.admin_ubs(),petita.set_local_admin(uuid,boolean) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION petita_private.has_local_admin(uuid,text),petita_private.local_admin_ubs(),petita_private.can_manage_ubs(text),petita_private.can_manage_profile(uuid) TO petita_access_executor;
GRANT EXECUTE ON FUNCTION petita.admin_scope(),petita.admin_ubs(),petita.set_local_admin(uuid,boolean) TO petita_runtime;
SET LOCAL ROLE petita_schema_owner;
ALTER POLICY access_profiles_read ON petita.profiles USING (petita_private.can_manage_profile(id) OR id=petita_private.actor_id());
ALTER POLICY access_profiles_update ON petita.profiles USING(petita_private.can_manage_profile(id) AND id<>petita_private.actor_id() AND active AND role IN ('patient','professional_pending','ubs_team')) WITH CHECK(petita_private.can_manage_profile(id) AND id<>petita_private.actor_id() AND role IN ('patient','professional_pending','ubs_team'));
ALTER POLICY access_requests_read ON petita_private.team_access_requests USING(petita_private.can_manage_ubs(requested_ubs_code) OR requester_id=petita_private.actor_id());
ALTER POLICY access_requests_decide ON petita_private.team_access_requests USING(petita_private.can_manage_ubs(requested_ubs_code) AND requester_id<>petita_private.actor_id() AND status='pending') WITH CHECK(petita_private.can_manage_ubs(requested_ubs_code) AND requester_id<>petita_private.actor_id() AND decided_by=petita_private.actor_id() AND status IN ('approved','rejected'));
ALTER POLICY access_memberships_read ON petita_private.ubs_memberships USING(petita_private.can_manage_ubs(ubs_code) OR profile_id=petita_private.actor_id());
ALTER POLICY access_memberships_insert ON petita_private.ubs_memberships WITH CHECK(petita_private.can_manage_ubs(ubs_code) AND profile_id<>petita_private.actor_id() AND approved_by=petita_private.actor_id());
ALTER POLICY access_memberships_update ON petita_private.ubs_memberships USING(petita_private.can_manage_ubs(ubs_code) AND profile_id<>petita_private.actor_id()) WITH CHECK(petita_private.can_manage_ubs(ubs_code) AND profile_id<>petita_private.actor_id());
ALTER POLICY access_events_insert ON petita_private.team_access_events WITH CHECK(petita_private.can_manage_ubs(ubs_code) AND actor_id=petita_private.actor_id() AND target_profile_id<>actor_id);
ALTER POLICY patient_link_read ON petita_private.patient_ubs_requests USING(petita_private.can_manage_ubs(ubs_code) OR requester_id=petita_private.actor_id());
ALTER POLICY patient_link_decide ON petita_private.patient_ubs_requests USING(petita_private.can_manage_ubs(ubs_code) AND requester_id<>petita_private.actor_id() AND status='pending') WITH CHECK(petita_private.can_manage_ubs(ubs_code) AND requester_id<>petita_private.actor_id() AND decided_by=petita_private.actor_id() AND status IN ('approved','rejected'));
ALTER POLICY patient_link_profile ON petita.profiles USING(petita_private.can_manage_profile(id) AND id<>petita_private.actor_id() AND active AND role='patient') WITH CHECK((petita_private.is_admin() OR ubs_code IS NULL OR petita_private.can_manage_ubs(ubs_code)) AND id<>petita_private.actor_id() AND role='patient');
ALTER POLICY patient_link_events ON petita_private.patient_ubs_events WITH CHECK((petita_private.is_admin() OR petita_private.local_admin_ubs() IS NOT NULL) AND actor_id=petita_private.actor_id() AND patient_id<>actor_id);
GRANT CREATE ON SCHEMA petita TO petita_access_executor;
SET LOCAL ROLE petita_access_executor;
CREATE OR REPLACE FUNCTION petita.list_professional_approvals() RETURNS TABLE(id uuid,requester_id uuid,display_name text,requested_ubs_code text,status text,created_at timestamptz)
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
BEGIN
 IF NOT (petita_private.is_admin() OR petita_private.local_admin_ubs() IS NOT NULL) THEN RAISE EXCEPTION 'not_authorized' USING ERRCODE='42501'; END IF;
 RETURN QUERY SELECT r.id,r.requester_id,p.display_name,r.requested_ubs_code,r.status,r.created_at FROM petita_private.team_access_requests r JOIN petita.profiles p ON p.id=r.requester_id WHERE r.status='pending' AND petita_private.can_manage_ubs(r.requested_ubs_code) AND p.active AND p.role IN ('professional_pending','ubs_team') ORDER BY r.created_at,r.id LIMIT 50;
END $$;
CREATE OR REPLACE FUNCTION petita.list_team_access_requests(p_limit integer DEFAULT 50)
RETURNS TABLE(id uuid,requester_id uuid,requested_ubs_code text,status text,created_at timestamptz)
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
BEGIN
  PERFORM petita_private.require_read_committed();
  IF NOT (petita_private.is_admin() OR petita_private.local_admin_ubs() IS NOT NULL) THEN RAISE EXCEPTION 'not_authorized' USING ERRCODE='42501'; END IF;
  IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 THEN RAISE EXCEPTION 'invalid_page' USING ERRCODE='22023'; END IF;
  RETURN QUERY SELECT r.id,r.requester_id,r.requested_ubs_code,r.status,r.created_at
    FROM petita_private.team_access_requests r WHERE r.status='pending' AND petita_private.can_manage_ubs(r.requested_ubs_code) ORDER BY r.created_at,r.id LIMIT p_limit;
END $$;
CREATE OR REPLACE FUNCTION petita.list_patient_ubs_requests() RETURNS TABLE(id uuid,patient_id uuid,display_name text,ubs_code text,status text,created_at timestamptz)
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$ BEGIN
 IF NOT (petita_private.is_admin() OR petita_private.local_admin_ubs() IS NOT NULL) THEN RAISE EXCEPTION 'not_authorized' USING ERRCODE='42501'; END IF;
 RETURN QUERY SELECT r.id,r.requester_id,p.display_name,r.ubs_code,r.status,r.created_at
 FROM petita_private.patient_ubs_requests r JOIN petita.profiles p ON p.id=r.requester_id
 WHERE r.status='pending' AND petita_private.can_manage_ubs(r.ubs_code) ORDER BY r.created_at LIMIT 100;
END $$;
CREATE OR REPLACE FUNCTION petita.decide_team_access_request(p_request_id uuid, p_approve boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE actor uuid; r petita_private.team_access_requests;
BEGIN
  PERFORM petita_private.require_read_committed();
  actor:=petita_private.actor_id();
  IF NOT (petita_private.is_admin() OR petita_private.local_admin_ubs() IS NOT NULL) THEN RAISE EXCEPTION 'not_authorized' USING ERRCODE='42501'; END IF;
  IF p_request_id IS NULL OR p_approve IS NULL THEN RAISE EXCEPTION 'invalid_decision' USING ERRCODE='22023'; END IF;
  SELECT * INTO r FROM petita_private.team_access_requests WHERE id=p_request_id;
  IF NOT FOUND OR r.requester_id=actor OR NOT petita_private.can_manage_ubs(r.requested_ubs_code) THEN RAISE EXCEPTION 'request_unavailable' USING ERRCODE='42501'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('petita.actor:'||r.requester_id::text,0));
  -- Every participant locks actor before request; competing decisions serialize.
  SELECT * INTO r FROM petita_private.team_access_requests WHERE id=p_request_id FOR UPDATE;
  IF NOT FOUND OR NOT petita_private.can_manage_ubs(r.requested_ubs_code) THEN RAISE EXCEPTION 'request_conflict' USING ERRCODE='P0001'; END IF;
  IF NOT (petita_private.is_admin() OR petita_private.local_admin_ubs() IS NOT NULL) OR NOT EXISTS(SELECT FROM petita.profiles WHERE id=r.requester_id AND active AND role IN ('professional_pending','ubs_team')) THEN
    RAISE EXCEPTION 'not_authorized' USING ERRCODE='42501';
  END IF;
  IF NOT EXISTS(SELECT FROM petita.ubs WHERE code=r.requested_ubs_code AND active) THEN
    RAISE EXCEPTION 'unit_unavailable' USING ERRCODE='42501';
  END IF;
  IF r.status<>'pending' THEN RAISE EXCEPTION 'request_conflict' USING ERRCODE='P0001'; END IF;
  UPDATE petita_private.team_access_requests SET status=CASE WHEN p_approve THEN 'approved' ELSE 'rejected' END,
    decided_by=actor,decided_at=statement_timestamp() WHERE id=r.id RETURNING * INTO r;
  IF p_approve THEN
    UPDATE petita.profiles SET role='ubs_team' WHERE id=r.requester_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'request_conflict' USING ERRCODE='P0001'; END IF;
    INSERT INTO petita_private.ubs_memberships(profile_id,ubs_code,active,approved_by,approved_at)
      VALUES(r.requester_id,r.requested_ubs_code,true,actor,r.decided_at)
      ON CONFLICT(profile_id) DO UPDATE SET ubs_code=excluded.ubs_code,active=true,
        approved_by=excluded.approved_by,approved_at=excluded.approved_at;
  END IF;
  INSERT INTO petita_private.team_access_events(request_id,target_profile_id,ubs_code,actor_id,event)
    VALUES(r.id,r.requester_id,r.requested_ubs_code,actor,r.status);
  RETURN jsonb_build_object('id',r.id,'status',r.status,'decided_by',r.decided_by,'decided_at',r.decided_at);
END $function$;
CREATE OR REPLACE FUNCTION petita.decide_patient_ubs(p_request_id uuid,p_approve boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE r petita_private.patient_ubs_requests; actor uuid:=petita_private.actor_id();
BEGIN
 PERFORM petita_private.require_read_committed();
 IF NOT (petita_private.is_admin() OR petita_private.local_admin_ubs() IS NOT NULL) OR p_approve IS NULL THEN RAISE EXCEPTION 'not_authorized' USING ERRCODE='42501'; END IF;
 SELECT * INTO r FROM petita_private.patient_ubs_requests WHERE id=p_request_id;
 IF NOT FOUND OR r.requester_id=actor OR NOT petita_private.can_manage_ubs(r.ubs_code) THEN RAISE EXCEPTION 'not_authorized' USING ERRCODE='42501'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('petita.actor:'||r.requester_id::text,0));
 SELECT * INTO r FROM petita_private.patient_ubs_requests WHERE id=p_request_id FOR UPDATE;
 IF NOT FOUND OR NOT petita_private.can_manage_ubs(r.ubs_code) THEN RAISE EXCEPTION 'already_decided' USING ERRCODE='P0001'; END IF;
 IF r.status<>'pending' THEN RAISE EXCEPTION 'already_decided' USING ERRCODE='P0001'; END IF;
 IF NOT EXISTS(SELECT FROM petita.profiles WHERE id=r.requester_id AND active AND role='patient' AND (petita_private.is_admin() OR ubs_code IS NULL OR ubs_code=r.ubs_code)) THEN RAISE EXCEPTION 'inactive_patient' USING ERRCODE='42501'; END IF;
 IF p_approve THEN
  IF NOT EXISTS(SELECT FROM petita.ubs WHERE code=r.ubs_code AND active) THEN RAISE EXCEPTION 'inactive_ubs' USING ERRCODE='42501'; END IF;
  UPDATE petita.profiles SET ubs_code=r.ubs_code WHERE id=r.requester_id;
 END IF;
 UPDATE petita_private.patient_ubs_requests SET status=CASE WHEN p_approve THEN 'approved' ELSE 'rejected' END,decided_by=actor,decided_at=now() WHERE id=r.id;
 INSERT INTO petita_private.patient_ubs_events(actor_id,patient_id,event) VALUES(actor,r.requester_id,CASE WHEN p_approve THEN 'approved' ELSE 'rejected' END);
 RETURN jsonb_build_object('id',r.id,'status',CASE WHEN p_approve THEN 'approved' ELSE 'rejected' END);
END $$;
CREATE OR REPLACE FUNCTION petita.revoke_ubs_team_access(p_profile_id uuid,p_reason text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE actor uuid; m petita_private.ubs_memberships;
BEGIN
  PERFORM petita_private.require_read_committed();
  actor:=petita_private.actor_id();
  IF NOT (petita_private.is_admin() OR petita_private.local_admin_ubs() IS NOT NULL) OR p_profile_id IS NULL OR p_profile_id=actor THEN
    RAISE EXCEPTION 'not_authorized' USING ERRCODE='42501';
  END IF;
  IF p_reason IS NULL OR length(btrim(p_reason)) NOT BETWEEN 3 AND 1000 THEN
    RAISE EXCEPTION 'invalid_reason' USING ERRCODE='22023';
  END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('petita.actor:'||p_profile_id::text,0));
  IF NOT (petita_private.is_admin() OR petita_private.local_admin_ubs() IS NOT NULL) THEN RAISE EXCEPTION 'not_authorized' USING ERRCODE='42501'; END IF;
  UPDATE petita_private.ubs_memberships SET active=false WHERE profile_id=p_profile_id AND active AND petita_private.can_manage_ubs(ubs_code) AND (petita_private.is_admin() OR NOT petita_private.has_local_admin(p_profile_id,ubs_code)) RETURNING * INTO m;
  IF NOT FOUND THEN RAISE EXCEPTION 'membership_unavailable' USING ERRCODE='P0001'; END IF;
  INSERT INTO petita_private.team_access_events(target_profile_id,ubs_code,actor_id,event,reason)
    VALUES(p_profile_id,m.ubs_code,actor,'revoked',btrim(p_reason));
  RETURN jsonb_build_object('profile_id',p_profile_id,'active',false);
END $$;
CREATE OR REPLACE FUNCTION petita.revoke_patient_ubs(p_patient_id uuid,p_reason text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$ BEGIN
 PERFORM petita_private.require_read_committed();
 IF NOT (petita_private.is_admin() OR petita_private.local_admin_ubs() IS NOT NULL) OR p_patient_id=petita_private.actor_id() OR p_reason IS NULL OR length(btrim(p_reason)) NOT BETWEEN 3 AND 1000 THEN RAISE EXCEPTION 'not_authorized' USING ERRCODE='42501'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('petita.actor:'||p_patient_id::text,0));
 UPDATE petita.profiles SET ubs_code=NULL WHERE id=p_patient_id AND active AND role='patient' AND petita_private.can_manage_ubs(ubs_code);
 IF NOT FOUND THEN RAISE EXCEPTION 'invalid_patient' USING ERRCODE='42501'; END IF;
 INSERT INTO petita_private.patient_ubs_events(actor_id,patient_id,event,reason) VALUES(petita_private.actor_id(),p_patient_id,'revoked',btrim(p_reason));
END $$;
SET LOCAL ROLE petita_schema_owner;
REVOKE CREATE ON SCHEMA petita FROM petita_access_executor,petita_authorizer;
REVOKE CREATE ON SCHEMA petita_private FROM petita_authorizer;
INSERT INTO petita_private.schema_migrations(version) VALUES(12);
COMMIT;
