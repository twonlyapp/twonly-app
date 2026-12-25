-- How this chat looks on this device: its bubble colors and background, as
-- JSON written and read by the app. NULL is the default look. The other
-- members are not told.
ALTER TABLE groups ADD COLUMN chat_design TEXT;
