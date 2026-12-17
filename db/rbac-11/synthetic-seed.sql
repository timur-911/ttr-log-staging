-- Artificial reference and sheet data only, no production rows.
BEGIN;
INSERT INTO public.competitions VALUES ('synthetic-cup','Synthetic Cup','2026-01-01','2026-01-03','UTC','test-v1'),('synthetic-other','Synthetic Other','2026-01-02','2026-01-03','UTC','test-v1');
INSERT INTO public.teams VALUES ('AAA','Synthetic Alpha'),('BBB','Synthetic Beta'),('CCC','Synthetic Gamma');
INSERT INTO public.players(name,sex) VALUES ('Synthetic Player A','M'),('Synthetic Player B','M'),('Synthetic Player C','F'),('Synthetic Player D','F'),('Synthetic Player E','M');
INSERT INTO public.officials(name,association_code) VALUES ('Synthetic Official U','AAA'),('Synthetic Official AU','BBB'),('Synthetic Official C','CCC');
INSERT INTO public.competition_entries VALUES ('synthetic-cup',1,'AAA'),('synthetic-cup',2,'BBB'),('synthetic-cup',3,'AAA'),('synthetic-cup',4,'BBB'),('synthetic-cup',5,'CCC'),('synthetic-other',1,'AAA'),('synthetic-other',5,'CCC');
INSERT INTO public.challenge_types VALUES (3,'Synthetic height',true),(4,'Synthetic angle',true),(5,'Synthetic visibility',true),(1,'Synthetic other',false);
INSERT INTO public.review_decisions(id,challenge_type_id,label,inconclusive)
SELECT (id*10+n)::smallint,id,'Synthetic decision '||n,n=3 FROM public.challenge_types CROSS JOIN generate_series(1,3) n;
INSERT INTO public.team_matches(competition_id,match_date,session_number,scheduled_time,table_number,stage,team_a,team_b,umpire_id,assistant_umpire_id) VALUES
('synthetic-cup','2026-01-01',1,'10:00',1,'Group','AAA','BBB',1,2),
('synthetic-cup','2026-01-02',1,'10:00',2,'Group','AAA','BBB',2,1),
('synthetic-cup','2026-01-03',1,'11:00',1,'Final',NULL,NULL,NULL,NULL),
('synthetic-other','2026-01-02',1,'12:00',1,'Group','AAA','CCC',1,3);
INSERT INTO public.ttr_sheet_snapshots(competition_id,spreadsheet_id,source_data,source_filename,source_scope) VALUES
('synthetic-cup','synthetic-old','{}','synthetic-old.xlsx','test'),
('synthetic-cup','synthetic-new','{}','synthetic-new.xlsx','test');
INSERT INTO public.ttr_sheet_observations(snapshot_id,sheet,source_cell,kind,payload) VALUES
(1,'Synthetic','A1','angle','{}'),(2,'Synthetic','A2','angle','{}'),(2,'Synthetic','A3','angle','{}'),(2,'Synthetic','A4','other','{}'),(2,'Synthetic','A5','angle','{}'),(2,'Synthetic','A6','angle','{}');
INSERT INTO public.ttr_supplemental_reviews(snapshot_id,competition_id,sheet,source_cell,kind,source_payload,source_reconciliation_status,record_status,challenge_type_id,challenge_target,reported_official,reported_call_result,challenge_outcome,measured_angle,reported_height_cm,reported_match_date,reported_table_number,server_player_name,server_team_code,player_link_status) VALUES
(1,'synthetic-cup','Synthetic','A1','angle','{}','SYNTHETIC','included_angle',4,'official','Synthetic Official U','Wrong call','successful',44,NULL,'2026-01-01',1,NULL,NULL,NULL),
(2,'synthetic-cup','Synthetic','A2','angle','{}','SYNTHETIC','included_angle',4,'official','Synthetic Official U','Wrong call','successful',37,NULL,'2026-01-01',1,'Synthetic Player B','BBB','direct_player_source'),
(2,'synthetic-cup','Synthetic','A3','angle','{}','SYNTHETIC','included_angle',4,'official','Synthetic Official U','Correct call','unsuccessful',25,NULL,'2026-01-01',1,'Synthetic Player B','BBB','direct_player_source'),
(2,'synthetic-cup','Synthetic','A4','other','{}','SYNTHETIC','included_other',3,'official','Synthetic Official AU','Wrong call','successful',NULL,12,'2026-01-02',2,NULL,NULL,NULL),
(2,'synthetic-cup','Synthetic','A5','angle','{}','SYNTHETIC','pending_review',4,'official','Synthetic Official U','Wrong call','successful',55,NULL,'2026-01-02',2,NULL,NULL,NULL),
(2,'synthetic-cup','Synthetic','A6','angle','{}','SYNTHETIC','included_angle',4,'official','Synthetic Official AU','Inconclusive','inconclusive',29,NULL,'2026-01-02',2,NULL,NULL,NULL);
COMMIT;
