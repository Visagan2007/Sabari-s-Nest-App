-- Run after audit_fixture.sql and the migration in an EMPTY local database.
-- Every assertion runs with an actual PostgREST role and a synthetic JWT UID.
BEGIN;
CREATE SCHEMA audit_tests;
GRANT USAGE ON SCHEMA audit_tests TO authenticated,anon;
CREATE FUNCTION audit_tests.assert(ok boolean,label text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF ok IS DISTINCT FROM true THEN RAISE EXCEPTION 'FAIL: %',label; END IF;
RAISE NOTICE 'PASS: %',label; END $$;
CREATE FUNCTION audit_tests.reject(statement text, expected text,label text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  BEGIN EXECUTE statement;
  EXCEPTION WHEN OTHERS THEN
    IF SQLSTATE <> expected THEN RAISE EXCEPTION 'FAIL: %: expected %, got %: %',label,expected,SQLSTATE,SQLERRM; END IF;
    RAISE NOTICE 'PASS: %',label; RETURN;
  END;
  RAISE EXCEPTION 'FAIL: %: statement unexpectedly allowed',label;
END $$;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA audit_tests TO authenticated,anon;

INSERT INTO auth.users(id,raw_user_meta_data) VALUES
('00000000-0000-0000-0000-000000000001','{"name":"Resident A","role":"admin"}'),
('00000000-0000-0000-0000-000000000002','{"name":"Resident B","role":"professional"}'),
('00000000-0000-0000-0000-000000000003','{"name":"Warden","role":"student"}'),
('00000000-0000-0000-0000-000000000004','{"name":"Other Room","role":"student"}'),
('00000000-0000-0000-0000-000000000005','{"name":"Admin","role":"student"}');
SELECT audit_tests.assert((SELECT role='student' FROM public.profiles WHERE id='00000000-0000-0000-0000-000000000001'),'signup cannot promote metadata admin');
SELECT audit_tests.assert((SELECT role='professional' FROM public.profiles WHERE id='00000000-0000-0000-0000-000000000002'),'professional signup preserved');
UPDATE public.profiles SET room_no='F1',bed_no='1' WHERE id='00000000-0000-0000-0000-000000000001';
UPDATE public.profiles SET room_no='F1',bed_no='2' WHERE id='00000000-0000-0000-0000-000000000002';
UPDATE public.profiles SET room_no='S1',bed_no='1' WHERE id='00000000-0000-0000-0000-000000000004';
UPDATE public.profiles SET role='warden' WHERE id='00000000-0000-0000-0000-000000000003';
UPDATE public.profiles SET role='admin' WHERE id='00000000-0000-0000-0000-000000000005';

SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claim.sub = '00000000-0000-0000-0000-000000000001';
SELECT audit_tests.assert(NOT public.is_staff(),'resident is not staff');
SELECT audit_tests.assert((SELECT count(*)=1 FROM public.profiles),'profile privacy');
SELECT audit_tests.assert((SELECT count(*)=2 FROM public.get_my_roommates()),'own room contacts available');
SELECT audit_tests.reject('UPDATE public.profiles SET role=''admin''','42501','resident role immutable');
SELECT audit_tests.reject('UPDATE public.profiles SET deposit_paid=true','42501','resident finance immutable');
SELECT audit_tests.reject('UPDATE public.profiles SET room_no=''S2''','42501','resident room immutable');
UPDATE public.profiles SET name='Updated',avatar_url='https://example.test/avatar';
SELECT audit_tests.assert((SELECT name='Updated' FROM public.profiles),'resident editable contact/avatar');
SELECT audit_tests.reject('SELECT public.delete_user_by_id(''00000000-0000-0000-0000-000000000002'')','42501','resident cannot delete users');
SELECT audit_tests.reject('SELECT public.expire_all_due_outpasses()','42501','resident cannot call expiry maintenance RPC');
SELECT audit_tests.reject('SELECT public.generate_monthly_rent_invoices()','42501','resident cannot generate invoices');

INSERT INTO public.tickets(id,student_id,title) VALUES
('10000000-0000-0000-0000-000000000001',auth.uid(),'Test');
SELECT audit_tests.reject('INSERT INTO public.tickets(student_id,status) VALUES(auth.uid(),''Resolved'')','42501','resident cannot create resolved tickets');
SELECT audit_tests.reject('UPDATE public.tickets SET assigned_to=auth.uid()','42501','resident cannot self assign tickets');
SELECT audit_tests.reject('UPDATE public.tickets SET status=''Resolved''','42501','resident cannot forge ticket resolution');
UPDATE public.tickets SET status='Closed';
SELECT audit_tests.assert((SELECT status='Closed' FROM public.tickets),'resident ticket closure works');
INSERT INTO public.ticket_comments(ticket_id,user_id,message) VALUES
('10000000-0000-0000-0000-000000000001',auth.uid(),'My comment');
SELECT audit_tests.reject('INSERT INTO public.ticket_comments(ticket_id,user_id,is_internal) VALUES(''10000000-0000-0000-0000-000000000001'',auth.uid(),true)','42501','resident cannot forge internal notes');
INSERT INTO public.ticket_activity(ticket_id,actor_id,action,new_value) VALUES
('10000000-0000-0000-0000-000000000001',auth.uid(),'status_changed','Closed');
SELECT audit_tests.reject('INSERT INTO public.ticket_activity(ticket_id,actor_id,action,new_value) VALUES(''10000000-0000-0000-0000-000000000001'',auth.uid(),''assigned_to_changed'',''admin'')','42501','resident cannot forge staff actions in own ticket log');
SELECT audit_tests.assert((SELECT count(*)=1 FROM public.ticket_activity),'resident can read own ticket activity');

SET LOCAL request.jwt.claim.sub = '00000000-0000-0000-0000-000000000002';
SELECT audit_tests.assert((SELECT count(*)=0 FROM public.tickets),'other resident ticket hidden');
SELECT audit_tests.reject('INSERT INTO public.ticket_comments(ticket_id,user_id,message) VALUES(''10000000-0000-0000-0000-000000000001'',auth.uid(),''Forged'')','42501','other ticket comment blocked');
SELECT audit_tests.reject('INSERT INTO public.ticket_activity(ticket_id,actor_id,action) VALUES(''10000000-0000-0000-0000-000000000001'',auth.uid(),''Forged'')','42501','other ticket activity blocked');

SET LOCAL request.jwt.claim.sub = '00000000-0000-0000-0000-000000000001';
INSERT INTO public.outpasses(id,student_id,departure_time,return_time) VALUES
('20000000-0000-0000-0000-000000000001',auth.uid(),now()+interval '1 hour',now()+interval '2 hours');
SELECT audit_tests.reject('INSERT INTO public.outpasses(student_id,departure_time,return_time) VALUES(auth.uid(),now()+interval ''1 hour'',now()+interval ''2 hours'')','23505','duplicate active pass blocked');
SELECT audit_tests.reject('UPDATE public.outpasses SET status=''approved'',approved_by=auth.uid()','42501','resident self approval blocked');
UPDATE public.outpasses SET status='rejected';
SELECT audit_tests.assert((SELECT status='rejected' FROM public.outpasses),'resident pending withdrawal works');
SELECT audit_tests.reject('INSERT INTO public.outpasses(student_id,status,departure_time,return_time) VALUES(auth.uid(),''approved'',now()+interval ''1 hour'',now()+interval ''2 hours'')','42501','preapproved pass insert blocked');
SELECT audit_tests.reject('INSERT INTO public.outpasses(student_id,departure_time,return_time) VALUES(auth.uid(),now(),now())','42501','zero duration request blocked');

-- Avatar INSERT and UPDATE are both required for upsert.
INSERT INTO storage.objects(bucket_id,name) VALUES('avatars',auth.uid()::text||'_avatar.png');
INSERT INTO storage.objects(bucket_id,name) VALUES('avatars',auth.uid()::text||'_avatar.png')
ON CONFLICT(bucket_id,name) DO UPDATE SET name=excluded.name;
SELECT audit_tests.assert((SELECT count(*)=1 FROM storage.objects),'avatar upsert works');
SELECT audit_tests.reject('INSERT INTO storage.objects(bucket_id,name) VALUES(''avatars'',''00000000-0000-0000-0000-000000000002_avatar.png'')','42501','other avatar write blocked');

-- UTC connection uses exactly the same IST cutoff rules as an IST connection.
SET LOCAL TIME ZONE 'UTC';
INSERT INTO public.mess_opt_ins(resident_id,opt_in_date,meal_type)
VALUES(auth.uid(),(now() AT TIME ZONE 'Asia/Kolkata')::date+1,'breakfast');
INSERT INTO public.mess_opt_ins(resident_id,opt_in_date,meal_type)
VALUES(auth.uid(),(now() AT TIME ZONE 'Asia/Kolkata')::date+1,'breakfast')
ON CONFLICT(resident_id,opt_in_date,meal_type) DO NOTHING;
SELECT audit_tests.assert((SELECT count(*)=1 FROM public.mess_opt_ins),'meal natural key repeat insert works');
SELECT audit_tests.reject('INSERT INTO public.mess_opt_ins(resident_id,opt_in_date,meal_type) VALUES(auth.uid(),(now() AT TIME ZONE ''Asia/Kolkata'')::date,''lunch'')','42501','past meal cutoff enforced');
DELETE FROM public.mess_opt_ins WHERE opt_in_date=(now() AT TIME ZONE 'Asia/Kolkata')::date+1;
SELECT audit_tests.assert((SELECT count(*)=0 FROM public.mess_opt_ins),'editable meal removal works');

SET LOCAL request.jwt.claim.sub = '00000000-0000-0000-0000-000000000003';
SELECT audit_tests.assert(public.is_staff(),'warden recognized as staff');
SELECT audit_tests.assert((SELECT count(*)=5 FROM public.profiles),'staff directory access');
SELECT audit_tests.reject('UPDATE public.profiles SET role=''admin'' WHERE id=auth.uid()','42501','warden cannot grant admin roles');
UPDATE public.profiles SET deposit_paid=true WHERE id='00000000-0000-0000-0000-000000000001';
UPDATE public.tickets SET status='Resolved' WHERE id='10000000-0000-0000-0000-000000000001';
SELECT audit_tests.assert((SELECT status='Resolved' FROM public.tickets LIMIT 1),'staff ticket resolution works');
SELECT audit_tests.assert((SELECT resolved_at IS NOT NULL FROM public.tickets LIMIT 1),'ticket resolution records its timestamp');
SELECT audit_tests.reject('SELECT public.delete_user_by_id(''00000000-0000-0000-0000-000000000003'')','42501','staff self deletion blocked');
SELECT audit_tests.reject('SELECT public.delete_user_by_id(''00000000-0000-0000-0000-000000000005'')','42501','privileged account deletion blocked');
SELECT audit_tests.reject('INSERT INTO public.rent_ledger(resident_id,month_year,amount_due) VALUES(''00000000-0000-0000-0000-000000000001'',''Bad'',-1)','23514','negative invoice blocked');

INSERT INTO public.rent_ledger(resident_id,month_year,amount_due,amount_paid,status) VALUES
('00000000-0000-0000-0000-000000000001','Older',100.50,20.25,NULL),
('00000000-0000-0000-0000-000000000001','Paid',1000,75,'paid'),
('00000000-0000-0000-0000-000000000001','Overpaid',50,75,'pending'),
('00000000-0000-0000-0000-000000000002','Other',999,0,'pending');
SELECT audit_tests.reject('INSERT INTO public.rent_ledger(resident_id,month_year,amount_due) VALUES(''00000000-0000-0000-0000-000000000001'',''Paid'',1000)','23505','duplicate billing month blocked');
SET LOCAL request.jwt.claim.sub = '00000000-0000-0000-0000-000000000001';
SELECT audit_tests.assert((public.get_my_payment_summary()->>'total_due')::numeric=80.25,'null status dues and overpayment clamp');
SELECT audit_tests.assert((public.get_my_payment_summary()->>'total_paid')::numeric=1095.25,'legacy paid marker and partial collection totals');
SELECT audit_tests.assert(jsonb_array_length(public.get_my_payment_summary()->'invoices')=3,'payment summary scoped to resident');
WITH changed AS (UPDATE public.rent_ledger SET status='paid' RETURNING id)
SELECT audit_tests.assert((SELECT count(*)=0 FROM changed),'resident cannot mark invoice paid');
SELECT audit_tests.reject('SELECT public.mark_rent_paid((SELECT id FROM public.rent_ledger LIMIT 1))','42501','payment RPC requires staff');

SET LOCAL request.jwt.claim.sub = '00000000-0000-0000-0000-000000000003';
SELECT public.update_resident_finances('00000000-0000-0000-0000-000000000001',
  (SELECT id FROM public.rent_ledger WHERE month_year='Paid'),1200.50,12000,true);
SELECT audit_tests.assert((SELECT amount_due=1200.50 AND amount_paid=1000 AND status='pending'
  FROM public.rent_ledger WHERE month_year='Paid'),'increased settled invoice preserves previous payment and reopens balance');
SELECT audit_tests.assert((SELECT security_deposit=12000 AND deposit_paid FROM public.profiles
  WHERE id='00000000-0000-0000-0000-000000000001'),'finance RPC updates deposit');
SELECT audit_tests.reject('SELECT public.update_resident_finances(''00000000-0000-0000-0000-000000000001'',
  (SELECT id FROM public.rent_ledger WHERE month_year=''Other''),99,3,false)','P0002','mismatched invoice cannot edit another resident');
SELECT audit_tests.assert((SELECT security_deposit=12000 AND deposit_paid FROM public.profiles
  WHERE id='00000000-0000-0000-0000-000000000001'),'failed finance RPC leaves deposit unchanged');
SELECT public.mark_rent_paid((SELECT id FROM public.rent_ledger WHERE month_year='Paid'));
SELECT audit_tests.assert((SELECT amount_paid=1200.50 AND status='paid' FROM public.rent_ledger
  WHERE month_year='Paid'),'payment RPC settles full amount atomically');
SELECT audit_tests.reject('UPDATE public.profiles SET bed_no=''A'' WHERE id=''00000000-0000-0000-0000-000000000002''','23505','letter and numeric bed aliases cannot double book');

RESET ROLE;
-- Create a previously stale request without the expiry trigger for this test.
ALTER TABLE public.outpasses DISABLE TRIGGER trg_outpass_auto_expire;
INSERT INTO public.outpasses(student_id,status,departure_time,return_time)
VALUES('00000000-0000-0000-0000-000000000001','pending',now()-interval '2 hours',now()-interval '1 hour');
ALTER TABLE public.outpasses ENABLE TRIGGER trg_outpass_auto_expire;
SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claim.sub = '00000000-0000-0000-0000-000000000001';
INSERT INTO public.outpasses(student_id,departure_time,return_time)
VALUES(auth.uid(),now()+interval '1 hour',now()+interval '2 hours');
SELECT audit_tests.assert((SELECT count(*)=1 FROM public.outpasses WHERE status='expired'),'insert expires stale pending pass atomically');
SET LOCAL request.jwt.claim.sub = '00000000-0000-0000-0000-000000000003';
SELECT audit_tests.assert(public.generate_monthly_rent_invoices()=3,'set based generation');
SELECT audit_tests.assert(public.generate_monthly_rent_invoices()=0,'repeat generation idempotent');
SET LOCAL TIME ZONE 'Asia/Kolkata';
SELECT audit_tests.assert(private.can_edit_meal((now() AT TIME ZONE 'Asia/Kolkata')::date+1,'dinner'),'IST connection same meal cutoff');
SELECT public.delete_user_by_id('00000000-0000-0000-0000-000000000004');
SELECT audit_tests.assert(NOT EXISTS(SELECT 1 FROM public.profiles WHERE id='00000000-0000-0000-0000-000000000004'),'staff resident deletion works');
ROLLBACK;
