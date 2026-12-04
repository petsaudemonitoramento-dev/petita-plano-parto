-- Isolated homologation only. Existing admin role remains global.
BEGIN;
DO $$ BEGIN
 IF current_setting('petita.migration_target',true) IS DISTINCT FROM 'isolated-homologation'
 OR (SELECT array_agg(version ORDER BY version) FROM petita_private.schema_migrations) IS DISTINCT FROM ARRAY[1,2,3,4,5,6,7,8,9,10,11,12]
 THEN RAISE EXCEPTION 'isolated homologation with migrations 001-012 required'; END IF;
END $$;
SET LOCAL ROLE petita_schema_owner;
CREATE TABLE petita_private.global_admin_promotions (
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 profile_id uuid NOT NULL REFERENCES petita.profiles(id),
 source_ubs_code text NOT NULL REFERENCES petita.ubs(code),
 actor_id uuid NOT NULL REFERENCES petita.profiles(id),
 created_at timestamptz NOT NULL DEFAULT now(),
 CHECK(profile_id<>actor_id)
);
ALTER TABLE petita_private.global_admin_promotions ENABLE ROW LEVEL SECURITY;
ALTER TABLE petita_private.global_admin_promotions FORCE ROW LEVEL SECURITY;
GRANT INSERT ON petita_private.global_admin_promotions TO petita_admin_request_executor;
GRANT USAGE ON SEQUENCE petita_private.global_admin_promotions_id_seq TO petita_admin_request_executor;
GRANT SELECT ON petita.ubs,petita_private.ubs_memberships TO petita_admin_request_executor;
CREATE POLICY global_promotion_audit ON petita_private.global_admin_promotions FOR INSERT TO petita_admin_request_executor
 WITH CHECK(petita_private.is_admin() AND actor_id=petita_private.actor_id() AND profile_id<>actor_id);
CREATE POLICY global_promotion_memberships ON petita_private.ubs_memberships FOR SELECT TO petita_admin_request_executor USING(petita_private.is_admin());
CREATE POLICY global_promotion_ubs ON petita.ubs FOR SELECT TO petita_admin_request_executor USING(active AND petita_private.is_admin());
CREATE POLICY global_promotion_profile ON petita.profiles FOR UPDATE TO petita_admin_request_executor
 USING(petita_private.is_admin() AND id<>petita_private.actor_id() AND active AND role='ubs_team' AND ubs_code IS NULL)
 WITH CHECK(petita_private.is_admin() AND id<>petita_private.actor_id() AND active AND role='admin' AND ubs_code IS NULL);
GRANT CREATE ON SCHEMA petita TO petita_admin_request_executor;
SET LOCAL ROLE petita_admin_request_executor;
CREATE FUNCTION petita.promote_global_admin(p_profile uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE a uuid:=petita_private.actor_id(); unit text;
BEGIN
 IF NOT petita_private.is_admin() OR p_profile IS NULL OR p_profile=a THEN RAISE EXCEPTION 'not_authorized' USING ERRCODE='42501'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('petita.actor:'||p_profile::text,0));
 IF NOT petita_private.is_admin() THEN RAISE EXCEPTION 'not_authorized' USING ERRCODE='42501'; END IF;
 SELECT m.ubs_code INTO unit FROM petita_private.ubs_memberships m
 JOIN petita.profiles p ON p.id=m.profile_id JOIN petita.ubs u ON u.code=m.ubs_code
 WHERE p.id=p_profile AND p.active AND p.role='ubs_team' AND p.ubs_code IS NULL AND m.active AND u.active;
 IF NOT FOUND THEN RAISE EXCEPTION 'approved professional required' USING ERRCODE='42501'; END IF;
 IF NOT EXISTS(SELECT 1 FROM petita_private.identities i JOIN petita_private.auth_provider_config c ON c.issuer=i.issuer
 JOIN neon_auth."user" n ON n.id::text=i.subject
 WHERE i.profile_id=p_profile AND n."emailVerified" IS TRUE AND n.banned IS FALSE)
 THEN RAISE EXCEPTION 'verified identity required' USING ERRCODE='42501'; END IF;
 UPDATE petita.profiles SET role='admin' WHERE id=p_profile AND active AND role='ubs_team' AND ubs_code IS NULL;
 IF NOT FOUND THEN RAISE EXCEPTION 'promotion_conflict' USING ERRCODE='P0001'; END IF;
 INSERT INTO petita_private.global_admin_promotions(profile_id,source_ubs_code,actor_id) VALUES(p_profile,unit,a);
 RETURN jsonb_build_object('profile_id',p_profile,'role','admin','admin_scope','global');
END $$;
CREATE FUNCTION petita.list_global_admins() RETURNS TABLE(profile_id uuid,display_name text)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
BEGIN
 IF NOT petita_private.is_admin() THEN RAISE EXCEPTION 'not_authorized' USING ERRCODE='42501'; END IF;
 RETURN QUERY SELECT p.id,p.display_name FROM petita.profiles p WHERE p.active AND p.role='admin' ORDER BY p.display_name,p.id LIMIT 200;
END $$;
REVOKE ALL ON FUNCTION petita.promote_global_admin(uuid),petita.list_global_admins() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION petita.promote_global_admin(uuid),petita.list_global_admins() TO petita_runtime;
SET LOCAL ROLE petita_schema_owner;
REVOKE CREATE ON SCHEMA petita FROM petita_admin_request_executor;
INSERT INTO petita_private.schema_migrations(version) VALUES(13);
COMMIT;
