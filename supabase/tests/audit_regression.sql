-- Run after audit_fixture.sql and combined_schema_backup.sql (or an upgraded local DB) in an EMPTY local database.
-- Every assertion runs with an actual PostgREST role and a synthetic JWT UID.
BEGIN;
CREATE SCHEMA audit_tests;
GRANT USAGE ON SCHEMA audit_tests TO authenticated,anon,service_role;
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
CREATE FUNCTION audit_tests.set_actor(p_uid text, p_role text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  PERFORM set_config('request.jwt.claim.sub', COALESCE(p_uid, ''), true);
  EXECUTE format('SET LOCAL ROLE %I', p_role);
END $$;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA audit_tests TO authenticated,anon,service_role;
-- TASK7_HELPER_END

INSERT INTO auth.users(id,raw_user_meta_data) VALUES
('00000000-0000-0000-0000-000000000001','{"name":"Resident A","role":"admin","is_approved":true}'),
('00000000-0000-0000-0000-000000000002','{"name":"Resident B","role":"professional"}'),
('00000000-0000-0000-0000-000000000003','{"name":"Warden","role":"student"}'),
('00000000-0000-0000-0000-000000000004','{"name":"Other Room","role":"student"}'),
('00000000-0000-0000-0000-000000000005','{"name":"Admin","role":"student"}');
SELECT audit_tests.assert((SELECT role='student' AND is_approved=false FROM public.profiles WHERE id='00000000-0000-0000-0000-000000000001'),'signup cannot promote metadata admin or self approve');
SELECT audit_tests.assert((SELECT role='professional' AND is_approved=false FROM public.profiles WHERE id='00000000-0000-0000-0000-000000000002'),'professional signup preserved as unapproved');

-- Seed staff roles and approved residents for baseline regression scenarios.
UPDATE public.profiles SET is_approved=true WHERE id IN ('00000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000004');
UPDATE public.profiles SET role='warden', is_approved=true WHERE id='00000000-0000-0000-0000-000000000003';
UPDATE public.profiles SET role='admin', is_approved=true WHERE id='00000000-0000-0000-0000-000000000005';

-- Temporarily seed unapproved Resident A with room/notification/meal rows to test approval gating.
UPDATE public.profiles SET room_no='F1', bed_no='1' WHERE id='00000000-0000-0000-0000-000000000001';
UPDATE public.profiles SET room_no='F1', bed_no='2' WHERE id='00000000-0000-0000-0000-000000000002';
INSERT INTO public.notifications(user_id,title,message) VALUES ('00000000-0000-0000-0000-000000000001','Pre-approval','Hidden');
INSERT INTO public.mess_opt_ins(resident_id,opt_in_date,meal_type) VALUES ('00000000-0000-0000-0000-000000000001',(now() AT TIME ZONE 'Asia/Kolkata')::date+1,'lunch');

SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claim.sub = '00000000-0000-0000-0000-000000000001';
SELECT audit_tests.assert((SELECT count(*)=0 FROM public.get_my_roommates()),'unapproved resident cannot view roommates');
SELECT audit_tests.reject('INSERT INTO public.tickets(student_id,title) VALUES(auth.uid(),''Unapproved'')','42501','unapproved resident cannot create tickets');
SELECT audit_tests.reject('INSERT INTO public.complaints(student_id,title) VALUES(auth.uid(),''Unapproved'')','42501','unapproved resident cannot create complaints');
SELECT audit_tests.reject('INSERT INTO public.outpasses(student_id,destination,departure_time,return_time) VALUES(auth.uid(),''Market'',now()+interval ''1 hour'',now()+interval ''2 hours'')','42501','unapproved resident cannot create outpasses');
SELECT audit_tests.reject('INSERT INTO public.mess_opt_ins(resident_id,opt_in_date,meal_type) VALUES(auth.uid(),(now() AT TIME ZONE ''Asia/Kolkata'')::date+1,''breakfast'')','42501','unapproved resident cannot insert mess opt-in');
WITH deleted_meals AS (DELETE FROM public.mess_opt_ins WHERE resident_id=auth.uid() RETURNING id)
SELECT audit_tests.assert((SELECT count(*)=0 FROM deleted_meals),'unapproved resident cannot delete mess opt-in');
SELECT audit_tests.assert((SELECT count(*)=0 FROM public.notifications),'unapproved resident cannot read notifications');
SELECT audit_tests.reject('INSERT INTO public.notifications(user_id,title,message) VALUES(auth.uid(),''Blocked'',''Unapproved'')','42501','unapproved resident cannot insert notifications');
WITH updated_notes AS (UPDATE public.notifications SET is_read=true WHERE user_id=auth.uid() RETURNING id)
SELECT audit_tests.assert((SELECT count(*)=0 FROM updated_notes),'unapproved resident cannot update notifications');

RESET ROLE;
DELETE FROM public.notifications WHERE user_id='00000000-0000-0000-0000-000000000001';
DELETE FROM public.mess_opt_ins WHERE resident_id='00000000-0000-0000-0000-000000000001';
UPDATE public.profiles SET room_no=NULL, bed_no=NULL WHERE id IN ('00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000002');

-- Atomic bed RPC authorization, approval gating, normalization, transfer, and vacancy checks.
SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claim.sub = '00000000-0000-0000-0000-000000000003';
SELECT audit_tests.reject('SELECT public.assign_bed(''00000000-0000-0000-0000-000000000001'',''F1'',''1'')','42501','assign_bed rejects unapproved resident');
SELECT audit_tests.reject('SELECT public.assign_bed(''00000000-0000-0000-0000-000000000003'',''F1'',''1'')','42501','assign_bed rejects staff account');
UPDATE public.profiles SET is_approved=true WHERE id='00000000-0000-0000-0000-000000000001';

SET LOCAL request.jwt.claim.sub = '00000000-0000-0000-0000-000000000001';
SELECT audit_tests.reject('SELECT public.assign_bed(auth.uid(),''F1'',''1'')','42501','resident cannot call assign_bed');
SELECT audit_tests.reject('SELECT public.vacate_bed(auth.uid(),''F1'',''1'')','42501','resident cannot call vacate_bed');
SELECT audit_tests.reject('SELECT public.transfer_bed(auth.uid(),''F1'',''1'',''F1'',''2'')','42501','resident cannot call transfer_bed');
SELECT audit_tests.reject('UPDATE public.beds SET is_occupied=true','42501','resident cannot directly write public.beds');

SET LOCAL request.jwt.claim.sub = '00000000-0000-0000-0000-000000000003';
SELECT public.assign_bed('00000000-0000-0000-0000-000000000001',' f1 ','01');
SELECT audit_tests.assert(
  EXISTS(SELECT 1 FROM public.profiles WHERE id='00000000-0000-0000-0000-000000000001' AND room_no='F1' AND bed_no='1')
  AND EXISTS(SELECT 1 FROM public.beds b JOIN public.rooms r ON r.id=b.room_id
             WHERE r.room_number='F1' AND b.bed_identifier='1' AND b.is_occupied=true AND b.resident_id='00000000-0000-0000-0000-000000000001'),
  'assign_bed normalizes room/bed and updates profiles and beds atomically'
);
SELECT audit_tests.reject('SELECT public.assign_bed(''00000000-0000-0000-0000-000000000002'',''F1'',''A'')','23505','assign_bed rejects occupied canonical bed alias');
SELECT public.assign_bed('00000000-0000-0000-0000-000000000002','F1','2');
SELECT audit_tests.reject('SELECT public.assign_bed(''00000000-0000-0000-0000-000000000002'',''F1'',''3'')','23505','assign_bed rejects already-assigned resident');
SELECT public.assign_bed('00000000-0000-0000-0000-000000000004','S1','1');

SELECT audit_tests.reject('SELECT public.transfer_bed(''00000000-0000-0000-0000-000000000004'',''S1'',''1'',''F1'',''1'')','23505','transfer_bed rejects occupied destination bed');
SELECT audit_tests.assert(
  EXISTS(SELECT 1 FROM public.profiles WHERE id='00000000-0000-0000-0000-000000000004' AND room_no='S1' AND bed_no='1')
  AND EXISTS(SELECT 1 FROM public.beds b JOIN public.rooms r ON r.id=b.room_id
             WHERE r.room_number='S1' AND b.bed_identifier='1' AND b.is_occupied=true AND b.resident_id='00000000-0000-0000-0000-000000000004')
  AND EXISTS(SELECT 1 FROM public.beds b JOIN public.rooms r ON r.id=b.room_id
             WHERE r.room_number='F1' AND b.bed_identifier='1' AND b.is_occupied=true AND b.resident_id='00000000-0000-0000-0000-000000000001'),
  'failed transfer_bed preserves source and destination occupancy'
);
SELECT audit_tests.reject('SELECT public.transfer_bed(''00000000-0000-0000-0000-000000000004'',''S1'',''2'',''S1'',''3'')','P0001','transfer_bed rejects source bed mismatch');
SELECT audit_tests.reject('SELECT public.transfer_bed(''00000000-0000-0000-0000-000000000004'',''S1'',''1'',''S1'',''A'')','22023','transfer_bed rejects canonical identical source and destination');
SELECT public.transfer_bed('00000000-0000-0000-0000-000000000004','S1','1','S2','2');
SELECT audit_tests.assert(
  EXISTS(SELECT 1 FROM public.profiles WHERE id='00000000-0000-0000-0000-000000000004' AND room_no='S2' AND bed_no='2')
  AND EXISTS(SELECT 1 FROM public.beds b JOIN public.rooms r ON r.id=b.room_id
             WHERE r.room_number='S1' AND b.bed_identifier='1' AND b.is_occupied=false AND b.resident_id IS NULL)
  AND EXISTS(SELECT 1 FROM public.beds b JOIN public.rooms r ON r.id=b.room_id
             WHERE r.room_number='S2' AND b.bed_identifier='2' AND b.is_occupied=true AND b.resident_id='00000000-0000-0000-0000-000000000004'),
  'transfer_bed moves resident and flips both beds atomically'
);

SELECT audit_tests.reject('SELECT public.vacate_bed(''00000000-0000-0000-0000-000000000004'',''S2'',''1'')','P0001','vacate_bed rejects expected bed mismatch');
SELECT public.vacate_bed('00000000-0000-0000-0000-000000000004','S2','2');
SELECT audit_tests.assert(
  EXISTS(SELECT 1 FROM public.profiles WHERE id='00000000-0000-0000-0000-000000000004' AND room_no IS NULL AND bed_no IS NULL)
  AND EXISTS(SELECT 1 FROM public.beds b JOIN public.rooms r ON r.id=b.room_id
             WHERE r.room_number='S2' AND b.bed_identifier='2' AND b.is_occupied=false AND b.resident_id IS NULL),
  'vacate_bed clears profile and bed atomically'
);
SELECT public.assign_bed('00000000-0000-0000-0000-000000000004','S1','1');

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
SELECT audit_tests.reject('SELECT public.generate_monthly_rent()','42501','resident cannot call legacy rent RPC');

INSERT INTO public.notifications(user_id,title,message) VALUES (auth.uid(),'Approved','Visible');
SELECT audit_tests.assert((SELECT count(*)=1 FROM public.notifications WHERE title='Approved'),'approved resident can insert and read notifications');
SELECT audit_tests.assert((SELECT count(*)>=1 FROM public.notifications WHERE title='Account Approved'),'approval trigger inserts resident notification');
INSERT INTO public.complaints(student_id,title,description) VALUES (auth.uid(),'Approved complaint','Valid');
SELECT audit_tests.assert((SELECT count(*)=1 FROM public.complaints),'approved resident can file complaints');

INSERT INTO public.tickets(id,student_id,title) VALUES
('10000000-0000-0000-0000-000000000001',auth.uid(),'Test'),
('10000000-0000-0000-0000-000000000002',auth.uid(),'Assigned later');
SELECT audit_tests.reject('INSERT INTO public.tickets(student_id,status) VALUES(auth.uid(),''Resolved'')','42501','resident cannot create resolved tickets');
SELECT audit_tests.reject('UPDATE public.tickets SET assigned_to=auth.uid() WHERE id=''10000000-0000-0000-0000-000000000001''','42501','resident cannot self assign tickets');
SELECT audit_tests.reject('UPDATE public.tickets SET status=''Resolved'' WHERE id=''10000000-0000-0000-0000-000000000001''','42501','resident cannot forge ticket resolution');
UPDATE public.tickets SET status='Closed' WHERE id='10000000-0000-0000-0000-000000000001';
SELECT audit_tests.assert((SELECT status='Closed' FROM public.tickets WHERE id='10000000-0000-0000-0000-000000000001'),'resident ticket closure works');
SELECT audit_tests.reject('UPDATE public.tickets SET status=''Closed'' WHERE id=''10000000-0000-0000-0000-000000000001''','42501','resident cannot re-close non-open ticket');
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
INSERT INTO public.outpasses(id,student_id,destination,departure_time,return_time) VALUES
('20000000-0000-0000-0000-000000000001',auth.uid(),'Library',now()+interval '1 hour',now()+interval '2 hours');
SELECT audit_tests.reject('INSERT INTO public.outpasses(student_id,destination,departure_time,return_time) VALUES(auth.uid(),''Library'',now()+interval ''1 hour'',now()+interval ''2 hours'')','23505','duplicate active pass blocked');
SELECT audit_tests.reject('UPDATE public.outpasses SET status=''approved'',approved_by=auth.uid()','42501','resident self approval blocked');
UPDATE public.outpasses SET status='rejected';
SELECT audit_tests.assert((SELECT status='rejected' FROM public.outpasses),'resident pending withdrawal works');
SELECT audit_tests.reject('INSERT INTO public.outpasses(student_id,destination,status,departure_time,return_time) VALUES(auth.uid(),''Library'',''approved'',now()+interval ''1 hour'',now()+interval ''2 hours'')','42501','preapproved pass insert blocked');
SELECT audit_tests.reject('INSERT INTO public.outpasses(student_id,destination,departure_time,return_time) VALUES(auth.uid(),''Library'',now(),now())','42501','zero duration request blocked');

-- Avatar INSERT and UPDATE are both required for upsert (full + 128px thumb).
INSERT INTO storage.objects(bucket_id,name) VALUES('avatars',auth.uid()::text||'_avatar.png');
INSERT INTO storage.objects(bucket_id,name) VALUES('avatars',auth.uid()::text||'_avatar.png')
ON CONFLICT(bucket_id,name) DO UPDATE SET name=excluded.name;
INSERT INTO storage.objects(bucket_id,name) VALUES('avatars',auth.uid()::text||'_avatar_thumb.png');
INSERT INTO storage.objects(bucket_id,name) VALUES('avatars',auth.uid()::text||'_avatar_thumb.png')
ON CONFLICT(bucket_id,name) DO UPDATE SET name=excluded.name;
SELECT audit_tests.assert((SELECT count(*)=2 FROM storage.objects),'avatar full and thumb upsert works');
SELECT audit_tests.reject('INSERT INTO storage.objects(bucket_id,name) VALUES(''avatars'',''00000000-0000-0000-0000-000000000002_avatar.png'')','42501','other avatar write blocked');
SELECT audit_tests.reject('INSERT INTO storage.objects(bucket_id,name) VALUES(''avatars'',''00000000-0000-0000-0000-000000000002_avatar_thumb.png'')','42501','other avatar thumb write blocked');
SELECT audit_tests.reject('INSERT INTO storage.objects(bucket_id,name) VALUES(''avatars'',auth.uid()::text||''_arbitrary.png'')','42501','arbitrary avatar filename blocked');
DELETE FROM storage.objects WHERE bucket_id='avatars' AND name=auth.uid()::text||'_avatar_thumb.png';
SELECT audit_tests.assert((SELECT count(*)=1 FROM storage.objects),'own avatar thumb delete works');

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
UPDATE public.tickets SET status='Assigned', assigned_to='00000000-0000-0000-0000-000000000003' WHERE id='10000000-0000-0000-0000-000000000002';
SELECT audit_tests.assert((SELECT status='Resolved' FROM public.tickets WHERE id='10000000-0000-0000-0000-000000000001'),'staff ticket resolution works');
SELECT audit_tests.assert((SELECT resolved_at IS NOT NULL FROM public.tickets WHERE id='10000000-0000-0000-0000-000000000001'),'ticket resolution records its timestamp');
SELECT audit_tests.reject('SELECT public.delete_user_by_id(''00000000-0000-0000-0000-000000000003'')','42501','staff self deletion blocked');
SELECT audit_tests.reject('SELECT public.delete_user_by_id(''00000000-0000-0000-0000-000000000005'')','42501','privileged account deletion blocked');
SELECT audit_tests.reject('INSERT INTO public.rent_ledger(resident_id,month_year,amount_due,due_date) VALUES(''00000000-0000-0000-0000-000000000001'',''Bad'',-1,CURRENT_DATE)','23514','negative invoice blocked');

SET LOCAL request.jwt.claim.sub = '00000000-0000-0000-0000-000000000001';
SELECT audit_tests.reject('UPDATE public.tickets SET status=''Closed'' WHERE id=''10000000-0000-0000-0000-000000000002''','42501','resident cannot close assigned ticket');
SELECT audit_tests.reject('UPDATE public.tickets SET status=''Closed'' WHERE id=''10000000-0000-0000-0000-000000000001''','42501','resident cannot close resolved ticket');

SET LOCAL request.jwt.claim.sub = '00000000-0000-0000-0000-000000000003';
INSERT INTO public.rent_ledger(resident_id,month_year,amount_due,amount_paid,status,due_date) VALUES
('00000000-0000-0000-0000-000000000001','Older',100.50,20.25,NULL,CURRENT_DATE),
('00000000-0000-0000-0000-000000000001','Paid',1000,75,'paid',CURRENT_DATE),
('00000000-0000-0000-0000-000000000001','Overpaid',50,75,'pending',CURRENT_DATE),
('00000000-0000-0000-0000-000000000002','Other',999,0,'pending',CURRENT_DATE);
SELECT audit_tests.reject('INSERT INTO public.rent_ledger(resident_id,month_year,amount_due,due_date) VALUES(''00000000-0000-0000-0000-000000000001'',''Paid'',1000,CURRENT_DATE)','23505','duplicate billing month blocked');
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
INSERT INTO public.outpasses(student_id,destination,status,departure_time,return_time)
VALUES('00000000-0000-0000-0000-000000000001','Market','pending',now()-interval '2 hours',now()-interval '1 hour');
ALTER TABLE public.outpasses ENABLE TRIGGER trg_outpass_auto_expire;
SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claim.sub = '00000000-0000-0000-0000-000000000001';
INSERT INTO public.outpasses(student_id,destination,departure_time,return_time)
VALUES(auth.uid(),'Market',now()+interval '1 hour',now()+interval '2 hours');
SELECT audit_tests.assert((SELECT count(*)=1 FROM public.outpasses WHERE status='expired'),'insert expires stale pending pass atomically');
SET LOCAL request.jwt.claim.sub = '00000000-0000-0000-0000-000000000003';
SELECT audit_tests.assert(public.generate_monthly_rent_invoices()=3,'set based generation');
SELECT audit_tests.assert(public.generate_monthly_rent_invoices()=0,'repeat generation idempotent');
SET LOCAL TIME ZONE 'Asia/Kolkata';
SELECT audit_tests.assert(private.can_edit_meal((now() AT TIME ZONE 'Asia/Kolkata')::date+1,'dinner'),'IST connection same meal cutoff');
SELECT public.delete_user_by_id('00000000-0000-0000-0000-000000000004');
SELECT audit_tests.assert(NOT EXISTS(SELECT 1 FROM public.profiles WHERE id='00000000-0000-0000-0000-000000000004'),'staff resident deletion works');
SELECT audit_tests.assert(
  EXISTS(SELECT 1 FROM public.beds b JOIN public.rooms r ON r.id=b.room_id
         WHERE r.room_number='S1' AND b.bed_identifier='1' AND b.is_occupied=false AND b.resident_id IS NULL),
  'delete_user_by_id clears assigned bed in public.beds'
);

RESET ROLE;
DELETE FROM auth.users WHERE id='00000000-0000-0000-0000-000000000002';
SELECT audit_tests.assert(
  EXISTS(SELECT 1 FROM public.beds b JOIN public.rooms r ON r.id=b.room_id
         WHERE r.room_number='F1' AND b.bed_identifier='2' AND b.is_occupied=false AND b.resident_id IS NULL),
  'direct auth user delete clears assigned bed via profile delete trigger'
);
UPDATE public.beds b
SET resident_id=NULL
FROM public.rooms r
WHERE b.room_id=r.id AND r.room_number='F1' AND b.bed_identifier='1';
SELECT audit_tests.assert(
  EXISTS(SELECT 1 FROM public.beds b JOIN public.rooms r ON r.id=b.room_id
         WHERE r.room_number='F1' AND b.bed_identifier='1' AND b.is_occupied=false AND b.resident_id IS NULL),
  'clearing beds.resident_id syncs is_occupied=false via trigger'
);

-- Verify pg_cron schedule registration when pg_cron or cron.job is present.
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron')
     OR to_regclass('cron.job') IS NOT NULL THEN
    IF to_regclass('cron.job') IS NULL THEN
      RAISE EXCEPTION 'FAIL: pg_cron extension installed without cron.job table';
    END IF;
    IF NOT EXISTS (
      SELECT 1 FROM cron.job
      WHERE jobname = 'expire-due-outpasses'
        AND schedule = '*/15 * * * *'
        AND command = 'SELECT public.expire_all_due_outpasses();'
    ) THEN
      RAISE EXCEPTION 'FAIL: pg_cron job expire-due-outpasses missing or misconfigured';
    END IF;
    IF NOT EXISTS (
      SELECT 1 FROM cron.job
      WHERE jobname = 'generate-monthly-rent-invoices'
        AND schedule = '5 0 1 * *'
        AND command = 'SELECT public.generate_monthly_rent_invoices();'
    ) THEN
      RAISE EXCEPTION 'FAIL: pg_cron job generate-monthly-rent-invoices missing or misconfigured';
    END IF;
    RAISE NOTICE 'PASS: pg_cron jobs registered';
  ELSE
    RAISE NOTICE 'SKIP: pg_cron not installed; cron.job schedule check skipped';
  END IF;
END $$;

-- Partial/full rent payment RPC, notification triggers & staff billing test
DO $$
DECLARE
  v_invoice_id uuid;
  v_partial_res jsonb;
  v_paid_res jsonb;
  v_resident_notes int;
  v_staff_notes int;
BEGIN
  PERFORM audit_tests.set_actor('00000000-0000-0000-0000-000000000005','authenticated');
  INSERT INTO public.rent_ledger(id,resident_id,month_year,amount_due,amount_paid,due_date,status)
  VALUES ('20000000-0000-0000-0000-000000000099','00000000-0000-0000-0000-000000000001','Test Month 2099',9000,0,'2099-01-08','pending')
  RETURNING id INTO v_invoice_id;

  v_partial_res := public.record_rent_payment(v_invoice_id, 4000, 'UPI', 'UTR-TEST-1');
  PERFORM audit_tests.assert(v_partial_res->>'status' = 'partial' AND (v_partial_res->>'amount_paid')::numeric = 4000, 'partial payment updates invoice cleanly');

  v_paid_res := public.record_rent_payment(v_invoice_id, 5000, 'Cash', 'REC-TEST-2');
  PERFORM audit_tests.assert(v_paid_res->>'status' = 'paid' AND (v_paid_res->>'amount_paid')::numeric = 9000, 'remaining payment settles invoice');

  PERFORM audit_tests.reject(
    format('SELECT public.record_rent_payment(%L::uuid, 0, ''UPI'', NULL)', v_invoice_id),
    '22023',
    'non-positive payment rejected'
  );

  INSERT INTO public.ticket_comments(ticket_id,user_id,is_internal,message)
  VALUES ('10000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000005',true,'Internal note silent');
  INSERT INTO public.ticket_comments(ticket_id,user_id,is_internal,message)
  VALUES ('10000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000005',false,'Public staff reply');

  PERFORM audit_tests.set_actor('00000000-0000-0000-0000-000000000001','authenticated');
  PERFORM audit_tests.reject(
    format('SELECT public.record_rent_payment(%L::uuid, 100, ''UPI'', NULL)', v_invoice_id),
    '42501',
    'resident cannot call record_rent_payment'
  );

  SELECT count(*) INTO v_resident_notes
  FROM public.notifications
  WHERE user_id='00000000-0000-0000-0000-000000000001'
    AND title IN ('New Rent Invoice','Payment Recorded','New Reply on Ticket');
  PERFORM audit_tests.assert(v_resident_notes >= 3, 'resident receives invoice, payment, and public reply notifications');

  PERFORM audit_tests.set_actor('00000000-0000-0000-0000-000000000001','authenticated');
  INSERT INTO public.ticket_comments(ticket_id,user_id,is_internal,message)
  VALUES ('10000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000001',false,'Resident follow-up');

  PERFORM audit_tests.set_actor('00000000-0000-0000-0000-000000000005','authenticated');
  SELECT count(*) INTO v_staff_notes
  FROM public.notifications
  WHERE user_id='00000000-0000-0000-0000-000000000005'
    AND title = 'Resident Reply on Ticket';
  PERFORM audit_tests.assert(v_staff_notes >= 1, 'staff notified on resident ticket comment');
END $$;

-- TASK7_ASSERTIONS_START
-- ============================================================================
-- Task 7: private push outbox, webhook idempotency, signing_keys RLS, and outpass signature guard
-- ============================================================================
RESET ROLE;

-- Seed unapproved resident for signing_keys gating check.
INSERT INTO auth.users(id,raw_user_meta_data) VALUES
('00000000-0000-0000-0000-000000000006','{"name":"Pending Resident","role":"student"}');

-- Seed active and inactive Ed25519 public keys as table owner.
INSERT INTO public.signing_keys(kid,algorithm,public_key_b64,is_active) VALUES
('k-active-1','ed25519','AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=',true),
('k-retired-1','ed25519','BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB=',false);

-- Notification insert triggers pending row in private.push_outbox + pg_notify wakeup.
INSERT INTO public.notifications(id,user_id,title,message) VALUES
('30000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000001','Outbox Trigger Test','Push wakeup');
SELECT audit_tests.assert(
  EXISTS (
    SELECT 1 FROM private.push_outbox
    WHERE notification_id = '30000000-0000-0000-0000-000000000001'
      AND user_id = '00000000-0000-0000-0000-000000000001'
      AND title = 'Outbox Trigger Test'
      AND message = 'Push wakeup'
      AND status = 'pending'
      AND attempts = 0
      AND next_attempt_at IS NOT NULL
  ),
  'notification insert enqueues pending row in private.push_outbox'
);
SELECT audit_tests.assert(
  EXISTS (
    SELECT 1 FROM pg_trigger t
    JOIN pg_class c ON c.oid = t.tgrelid
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public' AND c.relname = 'notifications'
      AND t.tgname = 'trg_notifications_enqueue_push_outbox'
      AND NOT t.tgisinternal
  )
  AND pg_get_functiondef('private.enqueue_push_outbox()'::regprocedure) ILIKE '%push_outbox_wakeup%',
  'enqueue_push_outbox trigger installed and emits push_outbox_wakeup'
);
SELECT audit_tests.reject(
  $$INSERT INTO private.push_outbox(title,status) VALUES('Bad status','queued')$$,
  '23514',
  'push_outbox rejects invalid status'
);

-- Webhook event idempotency PK and non-negative amount check.
INSERT INTO private.payment_webhook_events(provider,event_id,invoice_id,amount) VALUES
('razorpay','evt_test_1','20000000-0000-0000-0000-000000000099',500);
SELECT audit_tests.reject(
  $$INSERT INTO private.payment_webhook_events(provider,event_id,invoice_id,amount) VALUES('razorpay','evt_test_1','20000000-0000-0000-0000-000000000099',500)$$,
  '23505',
  'payment_webhook_events rejects duplicate provider+event_id'
);
SELECT audit_tests.reject(
  $$INSERT INTO private.payment_webhook_events(provider,event_id,amount) VALUES('razorpay','evt_neg',-1)$$,
  '23514',
  'payment_webhook_events rejects negative amount'
);
INSERT INTO public.rent_ledger(id,resident_id,month_year,amount_due,amount_paid,due_date,status) VALUES
('20000000-0000-0000-0000-000000000098','00000000-0000-0000-0000-000000000001','Disposable 2099',100,0,'2099-02-08','pending');
INSERT INTO private.payment_webhook_events(provider,event_id,invoice_id,amount) VALUES
('razorpay','evt_fk_set_null','20000000-0000-0000-0000-000000000098',100);
DELETE FROM public.rent_ledger WHERE id = '20000000-0000-0000-0000-000000000098';
SELECT audit_tests.assert(
  EXISTS (
    SELECT 1 FROM private.payment_webhook_events
    WHERE provider = 'razorpay' AND event_id = 'evt_fk_set_null' AND invoice_id IS NULL
  ),
  'deleting rent_ledger invoice preserves webhook event with null invoice_id'
);

-- Approved resident: notification trigger works without private grant; outbox/webhook isolated; signing_keys read-only active only.
SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claim.sub = '00000000-0000-0000-0000-000000000001';
INSERT INTO public.notifications(id,user_id,title,message) VALUES
('30000000-0000-0000-0000-000000000002',auth.uid(),'Resident Note','Triggers outbox');
SELECT audit_tests.assert(
  (SELECT count(*) = 1 FROM public.signing_keys)
  AND EXISTS (SELECT 1 FROM public.signing_keys WHERE kid = 'k-active-1' AND is_active = true)
  AND NOT EXISTS (SELECT 1 FROM public.signing_keys WHERE kid = 'k-retired-1'),
  'approved resident reads only active signing_keys'
);
SELECT audit_tests.reject(
  $$INSERT INTO public.signing_keys(kid,public_key_b64) VALUES('k-evil','CCCC')$$,
  '42501',
  'resident cannot insert signing_keys'
);
SELECT audit_tests.reject(
  $$UPDATE public.signing_keys SET is_active = false WHERE kid = 'k-active-1'$$,
  '42501',
  'resident cannot update signing_keys'
);
SELECT audit_tests.reject(
  $$DELETE FROM public.signing_keys WHERE kid = 'k-active-1'$$,
  '42501',
  'resident cannot delete signing_keys'
);
SELECT audit_tests.reject(
  $$SELECT 1 FROM private.push_outbox$$,
  '42501',
  'authenticated resident cannot read private.push_outbox'
);
SELECT audit_tests.reject(
  $$INSERT INTO private.push_outbox(title) VALUES('forged')$$,
  '42501',
  'authenticated resident cannot insert private.push_outbox'
);
SELECT audit_tests.reject(
  $$SELECT 1 FROM private.payment_webhook_events$$,
  '42501',
  'authenticated resident cannot read private.payment_webhook_events'
);
SELECT audit_tests.reject(
  $$INSERT INTO private.payment_webhook_events(provider,event_id) VALUES('razorpay','forged')$$,
  '42501',
  'authenticated resident cannot insert private.payment_webhook_events'
);
SELECT audit_tests.reject(
  $$SELECT private.enqueue_push_outbox()$$,
  '42501',
  'authenticated resident cannot execute private.enqueue_push_outbox'
);

-- Outpass signature forge guards for residents.
UPDATE public.outpasses
SET status = 'rejected'
WHERE student_id = auth.uid() AND lower(status) = 'pending';
SELECT audit_tests.reject(
  $$INSERT INTO public.outpasses(student_id,destination,departure_time,return_time,qr_signature) VALUES(auth.uid(),'Mall',now()+interval '1 hour',now()+interval '2 hours','forged-sig')$$,
  '42501',
  'resident cannot forge qr_signature on outpass insert'
);
SELECT audit_tests.reject(
  $$INSERT INTO public.outpasses(student_id,destination,departure_time,return_time,signed_kid) VALUES(auth.uid(),'Mall',now()+interval '1 hour',now()+interval '2 hours','k-active-1')$$,
  '42501',
  'resident cannot forge signed_kid on outpass insert'
);
INSERT INTO public.outpasses(id,student_id,destination,departure_time,return_time) VALUES
('20000000-0000-0000-0000-000000000088',auth.uid(),'Station',now()+interval '1 hour',now()+interval '2 hours');
SELECT audit_tests.reject(
  $$UPDATE public.outpasses SET qr_signature = 'forged-sig' WHERE id = '20000000-0000-0000-0000-000000000088'$$,
  '42501',
  'resident cannot forge qr_signature on outpass update'
);
SELECT audit_tests.reject(
  $$UPDATE public.outpasses SET signed_kid = 'k-active-1' WHERE id = '20000000-0000-0000-0000-000000000088'$$,
  '42501',
  'resident cannot forge signed_kid on outpass update'
);

-- Unapproved resident cannot see signing_keys.
SET LOCAL request.jwt.claim.sub = '00000000-0000-0000-0000-000000000006';
SELECT audit_tests.assert(
  (SELECT count(*) = 0 FROM public.signing_keys),
  'unapproved resident cannot read signing_keys'
);

-- Anon cannot access signing_keys or private tables.
RESET ROLE;
SET LOCAL ROLE anon;
SET LOCAL request.jwt.claim.sub = '';
SELECT audit_tests.reject(
  $$SELECT 1 FROM public.signing_keys$$,
  '42501',
  'anon cannot read signing_keys'
);
SELECT audit_tests.reject(
  $$SELECT 1 FROM private.push_outbox$$,
  '42501',
  'anon cannot read private.push_outbox'
);
SELECT audit_tests.reject(
  $$SELECT 1 FROM private.payment_webhook_events$$,
  '42501',
  'anon cannot read private.payment_webhook_events'
);

-- Table owner confirms resident notification enqueued and deletes cleanly via CASCADE.
RESET ROLE;
SELECT audit_tests.assert(
  EXISTS (
    SELECT 1 FROM private.push_outbox
    WHERE notification_id = '30000000-0000-0000-0000-000000000002'
      AND status = 'pending'
  ),
  'resident notification insert enqueues pending row in private.push_outbox'
);
DELETE FROM public.notifications WHERE id = '30000000-0000-0000-0000-000000000002';
SELECT audit_tests.assert(
  NOT EXISTS (
    SELECT 1 FROM private.push_outbox
    WHERE notification_id = '30000000-0000-0000-0000-000000000002'
  ),
  'deleting notification cascades to private.push_outbox'
);

-- service_role has full access to signing_keys, private outbox, webhook events, and outpass signature columns.
SET LOCAL ROLE service_role;
SELECT audit_tests.assert(
  (SELECT count(*) = 2 FROM public.signing_keys),
  'service_role reads active and retired signing_keys'
);
UPDATE private.push_outbox
SET status = 'sent', attempts = attempts + 1
WHERE notification_id = '30000000-0000-0000-0000-000000000001';
SELECT audit_tests.assert(
  EXISTS (
    SELECT 1 FROM private.push_outbox
    WHERE notification_id = '30000000-0000-0000-0000-000000000001'
      AND status = 'sent' AND attempts = 1
  ),
  'service_role updates private.push_outbox'
);
UPDATE public.outpasses
SET qr_signature = 'ed25519-sig-b64', signed_kid = 'k-active-1'
WHERE id = '20000000-0000-0000-0000-000000000088';
SELECT audit_tests.assert(
  EXISTS (
    SELECT 1 FROM public.outpasses
    WHERE id = '20000000-0000-0000-0000-000000000088'
      AND qr_signature = 'ed25519-sig-b64' AND signed_kid = 'k-active-1'
  ),
  'service_role writes outpass signature metadata'
);
RESET ROLE;

-- ============================================================================
-- Task 8: private.outpass_signing_queue trigger, deduplication, cascade, and isolation
-- ============================================================================
SELECT audit_tests.assert(
  EXISTS (
    SELECT 1 FROM pg_trigger t
    JOIN pg_class c ON c.oid = t.tgrelid
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public' AND c.relname = 'outpasses'
      AND t.tgname = 'trg_outpasses_enqueue_signing'
      AND NOT t.tgisinternal
  )
  AND pg_get_functiondef('private.enqueue_outpass_signing()'::regprocedure) ILIKE '%outpass_sign_wakeup%',
  'trg_outpasses_enqueue_signing installed and emits outpass_sign_wakeup'
);

-- Seed an isolated approved resident for outpass signing queue tests.
INSERT INTO auth.users(id,raw_user_meta_data) VALUES
('00000000-0000-0000-0000-000000000007','{"name":"Outpass Signing Resident","role":"student"}');
UPDATE public.profiles SET is_approved = true WHERE id = '00000000-0000-0000-0000-000000000007';

-- Unprivileged roles have zero privileges on private.outpass_signing_queue and its trigger function.
SELECT audit_tests.assert(
  NOT has_table_privilege('anon', 'private.outpass_signing_queue', 'SELECT')
  AND NOT has_table_privilege('authenticated', 'private.outpass_signing_queue', 'SELECT')
  AND NOT has_table_privilege('authenticated', 'private.outpass_signing_queue', 'INSERT')
  AND NOT has_table_privilege('authenticated', 'private.outpass_signing_queue', 'UPDATE')
  AND NOT has_table_privilege('authenticated', 'private.outpass_signing_queue', 'DELETE'),
  'anon and authenticated have zero table privileges on private.outpass_signing_queue'
);

SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claim.sub = '00000000-0000-0000-0000-000000000007';
SELECT audit_tests.reject(
  $$SELECT 1 FROM private.outpass_signing_queue$$,
  '42501',
  'authenticated resident cannot read private.outpass_signing_queue'
);
SELECT audit_tests.reject(
  $$INSERT INTO private.outpass_signing_queue(outpass_id,student_id) VALUES('20000000-0000-0000-0000-000000000088',auth.uid())$$,
  '42501',
  'authenticated resident cannot insert private.outpass_signing_queue'
);
SELECT audit_tests.reject(
  $$SELECT private.enqueue_outpass_signing()$$,
  '42501',
  'authenticated resident cannot execute private.enqueue_outpass_signing'
);

RESET ROLE;
SET LOCAL ROLE anon;
SET LOCAL request.jwt.claim.sub = '';
SELECT audit_tests.reject(
  $$SELECT 1 FROM private.outpass_signing_queue$$,
  '42501',
  'anon cannot read private.outpass_signing_queue'
);

-- Pending outpass does not enqueue; approving unsigned future outpass enqueues exactly 1 pending row.
RESET ROLE;
INSERT INTO public.outpasses(id,student_id,destination,departure_time,return_time,status) VALUES
('20000000-0000-0000-0000-000000000089','00000000-0000-0000-0000-000000000007','Airport',now()+interval '1 hour',now()+interval '4 hours','pending');
SELECT audit_tests.assert(
  NOT EXISTS (
    SELECT 1 FROM private.outpass_signing_queue
    WHERE outpass_id = '20000000-0000-0000-0000-000000000089'
  ),
  'pending outpass insert does not enqueue signing work'
);

UPDATE public.outpasses
SET status = 'approved'
WHERE id = '20000000-0000-0000-0000-000000000089';
SELECT audit_tests.assert(
  (SELECT count(*) = 1 FROM private.outpass_signing_queue
   WHERE outpass_id = '20000000-0000-0000-0000-000000000089'
     AND student_id = '00000000-0000-0000-0000-000000000007'
     AND status = 'pending'
     AND attempts = 0),
  'approving unsigned outpass enqueues exactly one pending signing row'
);

-- Repeated approved updates before or after signing never duplicate or reset signed rows.
UPDATE public.outpasses
SET destination = 'Airport Terminal 2', status = 'approved'
WHERE id = '20000000-0000-0000-0000-000000000089';
SELECT audit_tests.assert(
  (SELECT count(*) = 1 FROM private.outpass_signing_queue
   WHERE outpass_id = '20000000-0000-0000-0000-000000000089'),
  'repeated approved update before signing does not duplicate queue row'
);

SET LOCAL ROLE service_role;
UPDATE public.outpasses
SET qr_code_data = 'SN2.mock.sig', qr_signature = 'sig', signed_kid = 'k-active-1'
WHERE id = '20000000-0000-0000-0000-000000000089';
UPDATE private.outpass_signing_queue
SET status = 'signed', leased_until = NULL
WHERE outpass_id = '20000000-0000-0000-0000-000000000089';
UPDATE public.outpasses
SET destination = 'Airport Terminal 3', status = 'approved'
WHERE id = '20000000-0000-0000-0000-000000000089';
SELECT audit_tests.assert(
  (SELECT count(*) = 1 AND bool_and(status = 'signed')
   FROM private.outpass_signing_queue
   WHERE outpass_id = '20000000-0000-0000-0000-000000000089'),
  'updating already-signed approved outpass does not re-enqueue'
);

-- Deleting outpass cascades cleanly to private.outpass_signing_queue.
DELETE FROM public.outpasses WHERE id = '20000000-0000-0000-0000-000000000089';
SELECT audit_tests.assert(
  NOT EXISTS (
    SELECT 1 FROM private.outpass_signing_queue
    WHERE outpass_id = '20000000-0000-0000-0000-000000000089'
  ),
  'deleting outpass cascades to private.outpass_signing_queue'
);
RESET ROLE;

-- ============================================================================
-- Task 9: private.scheduler_sent_markers isolation and idempotent dedup
-- ============================================================================
SELECT audit_tests.assert(
  NOT has_table_privilege('anon', 'private.scheduler_sent_markers', 'SELECT')
  AND NOT has_table_privilege('anon', 'private.scheduler_sent_markers', 'INSERT')
  AND NOT has_table_privilege('anon', 'private.scheduler_sent_markers', 'UPDATE')
  AND NOT has_table_privilege('anon', 'private.scheduler_sent_markers', 'DELETE')
  AND NOT has_table_privilege('authenticated', 'private.scheduler_sent_markers', 'SELECT')
  AND NOT has_table_privilege('authenticated', 'private.scheduler_sent_markers', 'INSERT')
  AND NOT has_table_privilege('authenticated', 'private.scheduler_sent_markers', 'UPDATE')
  AND NOT has_table_privilege('authenticated', 'private.scheduler_sent_markers', 'DELETE'),
  'anon and authenticated have zero table privileges on private.scheduler_sent_markers'
);

SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claim.sub = '00000000-0000-0000-0000-000000000007';
SELECT audit_tests.reject(
  $$SELECT 1 FROM private.scheduler_sent_markers$$,
  '42501',
  'authenticated resident cannot read private.scheduler_sent_markers'
);
SELECT audit_tests.reject(
  $$INSERT INTO private.scheduler_sent_markers(marker_key) VALUES('rent_due:test:2099-02-08')$$,
  '42501',
  'authenticated resident cannot insert private.scheduler_sent_markers'
);

RESET ROLE;
SET LOCAL ROLE anon;
SET LOCAL request.jwt.claim.sub = '';
SELECT audit_tests.reject(
  $$SELECT 1 FROM private.scheduler_sent_markers$$,
  '42501',
  'anon cannot read private.scheduler_sent_markers'
);
SELECT audit_tests.reject(
  $$INSERT INTO private.scheduler_sent_markers(marker_key) VALUES('rent_due:test:2099-02-08')$$,
  '42501',
  'anon cannot insert private.scheduler_sent_markers'
);

RESET ROLE;
SET LOCAL ROLE service_role;
WITH first_claim AS (
  INSERT INTO private.scheduler_sent_markers(marker_key)
  VALUES ('rent_due:20000000-0000-0000-0000-000000000099:2099-02-08')
  ON CONFLICT (marker_key) DO NOTHING
  RETURNING marker_key
)
SELECT audit_tests.assert(
  (SELECT count(*) = 1 FROM first_claim),
  'service_role claims fresh scheduler_sent_markers key'
);

WITH duplicate_claim AS (
  INSERT INTO private.scheduler_sent_markers(marker_key)
  VALUES ('rent_due:20000000-0000-0000-0000-000000000099:2099-02-08')
  ON CONFLICT (marker_key) DO NOTHING
  RETURNING marker_key
)
SELECT audit_tests.assert(
  (SELECT count(*) = 0 FROM duplicate_claim)
  AND (SELECT count(*) = 1 FROM private.scheduler_sent_markers
       WHERE marker_key = 'rent_due:20000000-0000-0000-0000-000000000099:2099-02-08'),
  'duplicate scheduler_sent_markers insert is ignored idempotently'
);

DELETE FROM private.scheduler_sent_markers
WHERE marker_key = 'rent_due:20000000-0000-0000-0000-000000000099:2099-02-08';
SELECT audit_tests.assert(
  NOT EXISTS (
    SELECT 1 FROM private.scheduler_sent_markers
    WHERE marker_key = 'rent_due:20000000-0000-0000-0000-000000000099:2099-02-08'
  ),
  'service_role deletes scheduler_sent_markers key cleanly'
);
RESET ROLE;

ROLLBACK;
