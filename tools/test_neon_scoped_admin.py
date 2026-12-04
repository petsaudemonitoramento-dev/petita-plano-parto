#!/usr/bin/env python3
"""Synthetic, disposable Docker PostgreSQL; never connects to a live database."""
import json
import subprocess
import unittest
import test_neon_foundation as base
import test_neon_workflows as workflows
import test_neon_enrollment_sync as enrollment

class ScopedAdminTests(unittest.TestCase):
    def value(self, subject, query):
        return enrollment.request(subject, query).stdout.strip()
    def deny(self, subject, query):
        self.assertNotEqual(enrollment.request(subject, query, check=False).returncode, 0)
    def professional(self, unit):
        s = enrollment.fixture()
        p = self.value(s, 'SELECT petita.ensure_professional_profile()')
        op = enrollment.uid()
        r = json.loads(self.value(s, f"SELECT petita.request_ubs_team_access('{unit}','{op}')"))
        return s, p, r['id'], op
    def test_global_promotion_requires_verified_approved_professional(self):
        self.value('admin', f"SELECT petita.set_local_admin('{base.TEAM_A}',true)")
        s, p, req, _ = self.professional('TEST-B')
        self.deny('admin', f"SELECT petita.promote_global_admin('{p}')")
        self.value('admin', f"SELECT petita.decide_team_access_request('{req}',true)")
        self.deny('team-a', f"SELECT petita.promote_global_admin('{p}')")
        self.deny(s, f"SELECT petita.promote_global_admin('{p}')")
        self.deny('team-a', 'SELECT * FROM petita.list_global_admins()')
        base.sql(f"""UPDATE neon_auth."user" SET "emailVerified"=false WHERE id='{s}'""",'postgres')
        self.deny('admin', f"SELECT petita.promote_global_admin('{p}')")
        base.sql(f"""UPDATE neon_auth."user" SET "emailVerified"=true WHERE id='{s}'""",'postgres')
        result=json.loads(self.value('admin',f"SELECT petita.promote_global_admin('{p}')"))
        self.assertEqual(result['admin_scope'],'global')
        self.assertEqual(self.value(s,'SELECT petita.admin_scope()'),'global')
        self.assertEqual(self.value(s,'SELECT petita_private.is_admin()'),'t')
        self.assertEqual(self.value(s,"SELECT coalesce(petita_private.team_ubs(),'none')"),'none')
        self.assertEqual(self.value(s,'SELECT count(*) FROM petita.birth_plans'),'0')
        self.assertEqual(self.value('admin',f"SELECT count(*) FROM petita.list_global_admins() WHERE profile_id='{p}'"),'1')
        self.deny('admin', f"SELECT petita.promote_global_admin('{p}')")
        self.assertEqual(base.sql(f"SELECT count(*) FROM petita_private.global_admin_promotions WHERE profile_id='{p}' AND actor_id='{base.ADMIN}'",'postgres').stdout.strip(),'1')
        # Keep fixture state isolated from tests for mail-recipient counts.
        base.sql(f"UPDATE petita.profiles SET active=false WHERE id='{p}'",'postgres')
        self.value('admin', f"SELECT petita.set_local_admin('{base.TEAM_A}',false)")
    def test_scope_and_mail_routing(self):
        self.value('admin', f"SELECT petita.set_local_admin('{base.TEAM_A}',true)")
        self.value('admin', f"SELECT petita.set_local_admin('{base.TEAM_B}',true)")
        self.assertEqual(self.value('admin','SELECT petita.admin_scope()'),'global')
        self.assertEqual(self.value('team-a','SELECT petita.admin_scope()'),'local')
        self.assertEqual(self.value('team-a','SELECT petita.admin_ubs()'),'TEST-A')
        self.assertEqual(self.value('team-a','SELECT petita_private.is_admin()'),'f')
        self.deny('team-a', f"SELECT petita.set_local_admin('{base.TEAM_B}',true)")
        self.deny('team-a', 'SELECT * FROM petita.list_admin_candidates()')
        self.deny('team-a', 'SELECT * FROM petita.list_admin_requests()')
        self.assertEqual(self.value('team-a','SELECT count(*) FROM petita.birth_plans'),'0')
        a, pa, ra, op = self.professional('TEST-A')
        b, pb, rb, _ = self.professional('TEST-B')
        self.assertEqual(self.value('team-a',f"SELECT count(*) FROM petita.list_professional_approvals() WHERE id='{ra}'"),'1')
        self.assertEqual(self.value('team-a',f"SELECT count(*) FROM petita.list_professional_approvals() WHERE id='{rb}'"),'0')
        self.assertEqual(self.value('admin',f"SELECT count(*) FROM petita.list_professional_approvals() WHERE id IN ('{ra}','{rb}')"),'2')
        self.deny('team-a',f"SELECT petita.decide_team_access_request('{rb}',true)")
        # Idempotent request: one notification per eligible recipient.
        self.value(a,f"SELECT petita.request_ubs_team_access('TEST-A','{op}')")
        recipients = base.sql(f"SELECT recipient_id FROM petita_private.access_mail_outbox WHERE request_id='{ra}' ORDER BY recipient_id",'postgres').stdout.strip().splitlines()
        self.assertEqual(set(recipients),{base.ADMIN,base.TEAM_A})
        self.assertEqual(len(recipients),2)
        self.value('team-a',f"SELECT petita.decide_team_access_request('{ra}',true)")
        self.assertEqual(self.value(a,"SELECT role FROM petita.profiles"),'ubs_team')
        self.deny('team-a',f"SELECT petita.decide_team_access_request('{ra}',true)")
        self.assertEqual(base.sql(f"SELECT count(*) FROM petita_private.access_mail_outbox WHERE request_id='{ra}' AND event='approved' AND recipient_id='{pa}'",'postgres').stdout.strip(),'1')
        self.value('team-a',f"SELECT petita.revoke_ubs_team_access('{pa}','synthetic revoke')")
        self.deny('team-a',f"SELECT petita.revoke_ubs_team_access('{base.TEAM_B}','synthetic revoke')")
        self.deny('team-a','SELECT * FROM petita_private.access_mail_outbox')
        self.deny('team-a','SELECT * FROM petita_private.claim_access_mail()')
        # Patient linkage must also be scoped.
        s=enrollment.fixture()
        patient=self.value(s,'SELECT petita.ensure_patient_profile()')
        request=json.loads(self.value(s,f"SELECT petita.request_patient_ubs('TEST-B','{enrollment.uid()}')"))['id']
        self.deny('team-a',f"SELECT petita.decide_patient_ubs('{request}',true)")
        self.value('team-b',f"SELECT petita.decide_patient_ubs('{request}',true)")
        self.assertEqual(self.value(s,'SELECT petita_private.actor_ubs()'),'TEST-B')
        self.deny('team-a',f"SELECT petita.revoke_patient_ubs('{patient}','synthetic revoke')")
        self.value('admin',f"SELECT petita.set_local_admin('{base.TEAM_A}',false)")
        self.assertEqual(self.value('team-a','SELECT petita.admin_scope()'),'none')
        self.deny('team-a','SELECT * FROM petita.list_professional_approvals()')
    def test_questionnaire_versions_and_rls(self):
        self.value('admin', f"SELECT petita.set_local_admin('{base.TEAM_A}',true)")
        published = int(self.value('admin','SELECT max(version) FROM petita.questionnaire_versions WHERE published'))
        self.assertEqual(self.value('', 'SELECT count(*) FROM petita.questionnaire_versions WHERE published'),'1')
        statement = f"""INSERT INTO petita.questionnaire_versions(published,base_version,questions,created_by)
          SELECT false,version,questions,petita_private.actor_id() FROM petita.questionnaire_versions
          WHERE version={published} RETURNING version"""
        self.deny('team-a',statement)
        self.deny('patient-a',statement)
        draft = int(self.value('admin',statement))
        self.assertEqual(self.value('team-a',f'SELECT count(*) FROM petita.questionnaire_versions WHERE version={draft}'),'0')
        self.assertEqual(self.value('',f'SELECT count(*) FROM petita.questionnaire_versions WHERE version={draft}'),'0')
        self.deny('team-a',f'SELECT petita.publish_questionnaire({draft},{published})')
        self.deny('admin',f'UPDATE petita.questionnaire_versions SET published=true WHERE version={draft}')
        new = int(self.value('admin',f'SELECT petita.publish_questionnaire({draft},{published})'))
        self.assertGreater(new,published)
        self.deny('admin',f'SELECT petita.publish_questionnaire({draft},{published})')
        self.assertEqual(self.value('',f'SELECT count(*) FROM petita.questionnaire_versions WHERE version IN ({published},{new})'),'2')
        patient=enrollment.fixture()
        self.value(patient,'SELECT petita.ensure_patient_profile()')
        self.value(patient,f"""INSERT INTO petita.sync_consent_events(patient_id,terms_version,operation_id,action)
          VALUES(petita_private.actor_id(),'{enrollment.VER}','{enrollment.uid()}','grant')""")
        plan=enrollment.uid()
        self.value(patient,f"""INSERT INTO petita.birth_plans(id,patient_id,answers_json,questionnaire_version)
          VALUES('{plan}',petita_private.actor_id(),'{{"nome_gestante":["Sintetico"]}}',{published})""")
        self.deny(patient,f'UPDATE petita.birth_plans SET questionnaire_version={new} WHERE id=\'{plan}\'')
        self.deny(patient,f"""UPDATE petita.birth_plans SET answers_json='{{"q_desconhecida":["x"]}}' WHERE id='{plan}'""")
        self.assertEqual(self.value(patient,f"SELECT questionnaire_version FROM petita.birth_plans WHERE id='{plan}'"),str(published))
        self.assertEqual(self.value('admin',f"SELECT count(*) FROM petita.birth_plans WHERE id='{plan}'"),'0')
        self.value('admin', f"SELECT petita.set_local_admin('{base.TEAM_A}',false)")

    def test_general_admin_request_not_sent_to_local(self):
        self.value('admin',f"SELECT petita.set_local_admin('{base.TEAM_A}',true)")
        s=enrollment.uid()
        base.sql(f"""INSERT INTO neon_auth."user"(id,name,email,"emailVerified",banned) VALUES('{s}','Synthetic','{s}@example.invalid',true,false);
          INSERT INTO neon_auth.account("userId","providerId") VALUES('{s}','google')""",'postgres')
        p=self.value(s,'SELECT petita.ensure_admin_candidate()')
        recipients=base.sql(f"SELECT recipient_id FROM petita_private.access_mail_outbox WHERE kind='admin' AND request_id='{p}'",'postgres').stdout.strip().splitlines()
        self.assertIn(base.ADMIN,recipients)
        self.assertNotIn(base.TEAM_A,recipients)
        self.deny('team-a',f"SELECT petita.decide_admin_request('{p}',true)")
        self.value('admin',f"SELECT petita.decide_admin_request('{p}',false)")
        self.value('admin',f"SELECT petita.set_local_admin('{base.TEAM_A}',false)")

def main():
    created=False
    try:
        base.start_container(); created=True; base.setup_foundation()
        workflows.migration(2); workflows.migration(3)
        base.sql('''CREATE SCHEMA neon_auth;
          CREATE TABLE neon_auth."user"(id uuid PRIMARY KEY,name text,email text,"emailVerified" boolean,banned boolean);
          CREATE TABLE neon_auth.account("userId" uuid REFERENCES neon_auth."user"(id),"providerId" text,PRIMARY KEY("userId","providerId"));
          GRANT USAGE ON SCHEMA neon_auth TO petita_test_migrator WITH GRANT OPTION;
          GRANT SELECT ON neon_auth."user",neon_auth.account TO petita_test_migrator WITH GRANT OPTION;''','postgres')
        for name in ['004_auth_enrollment','005_sync_consent','006_patient_ubs','007_patient_signup','008_educational_knowledge','009_patient_no_ubs_preference','010_professional_enrollment','011_admin_google_approval','012_scoped_admin','013_global_admin_promotion','014_access_mail','015_questionnaire_versions']:
            base.sql(f"SET petita.migration_target='isolated-homologation'; SET petita.auth_issuer='{base.ISSUER}';\n"+(base.MIGRATIONS/f'{name}.up.sql').read_text(),'petita_test_migrator')
        result=unittest.TextTestRunner(verbosity=2).run(unittest.defaultTestLoader.loadTestsFromTestCase(ScopedAdminTests))
        return 0 if result.wasSuccessful() else 1
    except subprocess.CalledProcessError as e:
        print('Isolated setup failed:',e.stderr); return 1
    finally:
        if created: base.docker('rm','-f',base.CONTAINER,check=False)
if __name__=='__main__':raise SystemExit(main())
