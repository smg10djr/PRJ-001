CREATE TABLE sys_profile (
 user_id INTEGER PRIMARY KEY REFERENCES wms_user, label TEXT NOT NULL DEFAULT '',
 restricted INTEGER NOT NULL DEFAULT 0 CHECK(restricted IN (0,1))
) STRICT;
CREATE TABLE sys_team (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL UNIQUE) STRICT;
CREATE TABLE sys_member (
 team_id INTEGER NOT NULL REFERENCES sys_team, user_id INTEGER NOT NULL REFERENCES wms_user,
 warehouse_id INTEGER NOT NULL REFERENCES warehouse, owner_id INTEGER NOT NULL REFERENCES party,
 PRIMARY KEY(team_id,user_id,warehouse_id,owner_id)
) STRICT;
CREATE INDEX sys_member_user ON sys_member(user_id);
CREATE TABLE sys_role (
 team_id INTEGER NOT NULL REFERENCES sys_team, role TEXT NOT NULL, PRIMARY KEY(team_id,role)
) STRICT;
CREATE TABLE sys_access (
 team_id INTEGER NOT NULL REFERENCES sys_team, path TEXT NOT NULL, PRIMARY KEY(team_id,path)
) STRICT;
CREATE TABLE sys_managed (grant_id INTEGER PRIMARY KEY REFERENCES scope_grant) STRICT;
CREATE TABLE sys_program (
 path TEXT PRIMARY KEY, description TEXT NOT NULL, enabled INTEGER NOT NULL CHECK(enabled IN (0,1))
) STRICT;
CREATE TABLE sys_menu (
 path TEXT PRIMARY KEY, label TEXT NOT NULL, section TEXT NOT NULL, position INTEGER NOT NULL,
 icon TEXT NOT NULL, enabled INTEGER NOT NULL CHECK(enabled IN (0,1))
) STRICT;
CREATE TABLE sys_code (
 category TEXT NOT NULL, code TEXT NOT NULL, label TEXT NOT NULL,
 position INTEGER NOT NULL, enabled INTEGER NOT NULL CHECK(enabled IN (0,1)),
 PRIMARY KEY(category,code)
) STRICT;
CREATE TABLE sys_event (
 id INTEGER PRIMARY KEY, actor_id INTEGER NOT NULL REFERENCES wms_user, operation TEXT NOT NULL,
 target TEXT NOT NULL, occurred_at INTEGER NOT NULL
) STRICT;
