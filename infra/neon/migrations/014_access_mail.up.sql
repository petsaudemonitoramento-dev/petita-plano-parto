-- Candidate, isolated homologation only. No sender secrets or login accounts.
BEGIN;
DO $$ BEGIN
 IF current_setting('petita.migration_target',true) IS DISTINCT FROM 'isolated-homologation'
 OR (SELECT array_agg(version ORDER BY version) FROM petita_private.schema_migrations) NOT IN (ARRAY[1,2,3,4,5,6,7,8,9,10,11,12,13], ARRAY[1,2,3,4,5,6,7,8,9,10,11,12,13,15])
 THEN RAISE EXCEPTION 'isolated homologation with migrations 001-013 required'; END IF;
END $$;
-- Only the dedicated worker role executes the bounded delivery functions.
GRANT USAGE ON SCHEMA neon_auth TO petita_authorizer;
GRANT SELECT(id,email,"emailVerified",banned) ON neon_auth."user" TO petita_authorizer;
SET LOCAL ROLE petita_schema_owner;
GRANT SELECT ON petita_private.auth_provider_config TO petita_authorizer;
CREATE POLICY mail_provider_authorizer ON petita_private.auth_provider_config FOR SELECT TO petita_authorizer USING(true);
CREATE TABLE petita_private.access_mail_outbox (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 kind text NOT NULL CHECK(kind IN ('professional','patient','admin')),
 request_id uuid NOT NULL,
 recipient_id uuid NOT NULL REFERENCES petita.profiles(id),
 ubs_code text REFERENCES petita.ubs(code),
 event text NOT NULL CHECK(event IN ('pending','approved','rejected')),
 status text NOT NULL DEFAULT 'pending' CHECK(status IN ('pending','sending','sent','failed','suppressed')),
 attempts integer NOT NULL DEFAULT 0 CHECK(attempts BETWEEN 0 AND 5),
 available_at timestamptz NOT NULL DEFAULT now(),
 created_at timestamptz NOT NULL DEFAULT now(),
 claim_token uuid, provider_id text,
 CHECK((kind='admin')=(ubs_code IS NULL)),
 UNIQUE(kind,request_id,recipient_id,event)
);
CREATE INDEX access_mail_pending_idx ON petita_private.access_mail_outbox(available_at,created_at) WHERE status IN ('pending','sending');
ALTER TABLE petita_private.access_mail_outbox ENABLE ROW LEVEL SECURITY;
ALTER TABLE petita_private.access_mail_outbox FORCE ROW LEVEL SECURITY;
GRANT SELECT,INSERT,UPDATE ON petita_private.access_mail_outbox TO petita_authorizer;
CREATE POLICY mail_authorizer ON petita_private.access_mail_outbox TO petita_authorizer USING(true) WITH CHECK(true);
GRANT USAGE ON SCHEMA petita_private TO petita_mail_worker;
GRANT CREATE ON SCHEMA petita_private TO petita_authorizer;
SET LOCAL ROLE petita_authorizer;
CREATE FUNCTION petita_private.queue_access_mail() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE k text; unit text; evt text; request uuid;
BEGIN
 IF TG_TABLE_NAME='team_access_requests' THEN k:='professional'; unit:=NEW.requested_ubs_code; request:=NEW.id;
 ELSIF TG_TABLE_NAME='patient_ubs_requests' THEN k:='patient'; unit:=NEW.ubs_code; request:=NEW.id;
 ELSIF TG_TABLE_NAME='admin_access_requests' THEN k:='admin'; unit:=NULL; request:=NEW.requester_id;
 ELSE RAISE EXCEPTION 'invalid notification source'; END IF;
 evt:=NEW.status;
 IF TG_OP='INSERT' AND evt='pending' THEN
 INSERT INTO petita_private.access_mail_outbox(kind,request_id,recipient_id,ubs_code,event)
 SELECT k,request,p.id,unit,evt FROM petita.profiles p WHERE p.active AND p.id<>NEW.requester_id
 AND (p.role='admin' OR petita_private.has_local_admin(p.id,unit))
 ON CONFLICT DO NOTHING;
 ELSIF TG_OP='UPDATE' THEN
 IF OLD.status='pending' AND evt IN ('approved','rejected') THEN
 INSERT INTO petita_private.access_mail_outbox(kind,request_id,recipient_id,ubs_code,event)
 VALUES(k,request,NEW.requester_id,unit,evt) ON CONFLICT DO NOTHING;
 END IF;
 END IF;
 RETURN NEW;
END $$;
CREATE FUNCTION petita_private.claim_access_mail() RETURNS TABLE(id uuid,lease uuid,email text,kind text,event text,ubs_name text)
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
BEGIN
 UPDATE petita_private.access_mail_outbox o SET status='failed',claim_token=NULL
 WHERE o.status IN ('pending','sending') AND o.available_at<=now() AND (o.attempts>=5 OR o.created_at<now()-interval '20 hours');
 RETURN QUERY
 WITH candidate AS (
 SELECT o.id FROM petita_private.access_mail_outbox o WHERE o.status IN ('pending','sending') AND o.available_at<=now()
 AND o.attempts<5 AND o.created_at>=now()-interval '20 hours' ORDER BY o.created_at,o.id LIMIT 10 FOR UPDATE SKIP LOCKED
 ), claimed AS (
 UPDATE petita_private.access_mail_outbox o SET status='sending',attempts=o.attempts+1,available_at=now()+interval '3 minutes',claim_token=gen_random_uuid()
 FROM candidate c WHERE o.id=c.id RETURNING o.*
 )
 SELECT c.id,c.claim_token,
 CASE WHEN p.active AND (c.event<>'pending' OR p.role='admin' OR petita_private.has_local_admin(p.id,c.ubs_code))
 THEN recipient.email ELSE NULL END,
 c.kind,c.event,CASE WHEN c.event='pending' THEN u.name ELSE NULL END
 FROM claimed c JOIN petita.profiles p ON p.id=c.recipient_id LEFT JOIN petita.ubs u ON u.code=c.ubs_code
 LEFT JOIN LATERAL (
 SELECT a.email FROM petita_private.identities i
 JOIN petita_private.auth_provider_config config ON config.issuer=i.issuer
 JOIN neon_auth."user" a ON a.id::text=i.subject
 WHERE i.profile_id=p.id AND a."emailVerified" IS TRUE AND a.banned IS FALSE
 ORDER BY i.created_at LIMIT 1
 ) recipient ON true;
END $$;
CREATE FUNCTION petita_private.finish_access_mail(p_id uuid,p_lease uuid,p_status text,p_provider_id text) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
BEGIN
 IF p_status IS NULL OR p_status NOT IN ('sent','retry','suppressed','failed') OR (p_status='sent' AND (p_provider_id IS NULL OR length(p_provider_id)>200)) THEN RAISE EXCEPTION 'invalid result'; END IF;
 UPDATE petita_private.access_mail_outbox o SET
 status=CASE WHEN p_status='retry' AND o.attempts<5 THEN 'pending' WHEN p_status='retry' THEN 'failed' ELSE p_status END,
 provider_id=CASE WHEN p_status='sent' THEN p_provider_id ELSE NULL END,claim_token=NULL,
 available_at=CASE WHEN p_status='retry' THEN now()+interval '5 minutes' * o.attempts ELSE now() END
 WHERE o.id=p_id AND o.claim_token=p_lease AND o.status='sending';
 RETURN FOUND;
END $$;
REVOKE ALL ON FUNCTION petita_private.queue_access_mail(),petita_private.claim_access_mail(),petita_private.finish_access_mail(uuid,uuid,text,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION petita_private.queue_access_mail() TO petita_schema_owner;
GRANT EXECUTE ON FUNCTION petita_private.claim_access_mail(),petita_private.finish_access_mail(uuid,uuid,text,text) TO petita_mail_worker;
SET LOCAL ROLE petita_schema_owner;
CREATE TRIGGER notify_team_access AFTER INSERT OR UPDATE OF status ON petita_private.team_access_requests FOR EACH ROW EXECUTE FUNCTION petita_private.queue_access_mail();
CREATE TRIGGER notify_admin_access AFTER INSERT OR UPDATE OF status ON petita_private.admin_access_requests FOR EACH ROW EXECUTE FUNCTION petita_private.queue_access_mail();
CREATE TRIGGER notify_patient_link AFTER INSERT OR UPDATE OF status ON petita_private.patient_ubs_requests FOR EACH ROW EXECUTE FUNCTION petita_private.queue_access_mail();
REVOKE CREATE ON SCHEMA petita_private FROM petita_authorizer;
INSERT INTO petita_private.schema_migrations(version) VALUES(14);
COMMIT;
