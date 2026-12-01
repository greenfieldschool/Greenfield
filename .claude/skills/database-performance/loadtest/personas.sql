-- Extra people for the equivalence check: a super admin, a subject-only teacher, a conductor, a parent of two.
begin; set local session_replication_role = replica;
insert into auth.users(id, email) values (md5('staff:52')::uuid, 'sa@test.local') on conflict do nothing;
insert into profiles(id, role, full_name) values (md5('staff:52')::uuid, 'super_admin', 'Super Admin') on conflict do nothing;
insert into student_guardians(student_id, guardian_id, relationship) values (md5('student:46')::uuid, md5('guardian:5')::uuid, 'parent') on conflict do nothing;
commit;
