-- How a pot answers, and in which language the agents of a user do (P93), on
-- top of chat_files/schema.sql. Every pot answers briefly until the user
-- chooses otherwise.
ALTER TABLE pots ADD COLUMN answer_length TEXT NOT NULL DEFAULT 'short'
 CHECK(answer_length IN ('short','normal','detailed'));

CREATE TABLE reply_languages (
 owner_user TEXT PRIMARY KEY,
 -- NULL until the user chooses: then what was saved for questions counts
 -- (agent_preferences.rs), and without that the language of the app.
 choice TEXT CHECK(choice IS NULL OR choice IN ('app','zh-Hant','en')),
 -- What the user's app is shown in, as the last app to change it said.
 app_language TEXT CHECK(app_language IS NULL OR app_language IN ('zh-Hant','en'))
);
