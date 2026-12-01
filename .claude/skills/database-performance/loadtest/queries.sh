for who in staff:1 staff:10 staff:49 parentuser:5 learneruser:45; do
./timeq.sh $who "all questions (old Tests list)" "select test_id, question_type from exam_questions order by id limit 1000"
./timeq.sh $who "dashboard: count learners" "select count(*) from students where status in ('active','enrolled')"
./timeq.sh $who "dashboard: count classes" "select count(*) from classes where active"
./timeq.sh $who "dashboard: open sessions" "select s.id, (select name from exam_tests t where t.id=s.test_id), (select name from classes c where c.id=s.class_id) from exam_test_sessions s where active and status='active' order by ends_at limit 200"
./timeq.sh $who "dashboard: attendance today" "select status from student_attendance where date = '2026-11-30' limit 5000"
./timeq.sh $who "test page: questions" "select * from exam_questions where test_id = md5('test:13')::uuid order by created_at desc"
./timeq.sh $who "test page: sessions" "select id from exam_test_sessions where test_id = md5('test:13')::uuid"
./timeq.sh $who "portal: attendance (1 learner)" "select status from student_attendance where student_id = md5('student:45')::uuid and date >= '2026-09-01'"
./timeq.sh $who "welfare for a class" "select student_id, criterion_id, rating from welfare_ratings where student_id = any(array(select md5('student:'||g)::uuid from generate_series(41,60) g))"
./timeq.sh $who "scores for a class" "select assessment_id, student_id, score from academic_assessment_scores where assessment_id = any(array(select md5('assess:'||(3000+k*10+a))::uuid from generate_series(1,12) k, generate_series(1,4) a))"
./timeq.sh $who "profile role (every request)" "select role from profiles where id = md5('$who')::uuid"
echo
done
