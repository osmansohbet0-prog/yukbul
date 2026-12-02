CREATE TABLE IF NOT EXISTS listing_videos (
  listing_id TEXT PRIMARY KEY REFERENCES listings(id) ON DELETE CASCADE,
  mime_type TEXT NOT NULL CHECK(mime_type IN ('video/mp4','video/webm')),
  byte_size INTEGER NOT NULL CHECK(byte_size>0 AND byte_size<=10485760),
  chunk_count INTEGER NOT NULL CHECK(chunk_count BETWEEN 1 AND 20),
  status TEXT NOT NULL DEFAULT 'pending' CHECK(status IN ('pending','approved','rejected')),
  uploaded_at INTEGER NOT NULL DEFAULT (unixepoch()),
  reviewed_at INTEGER,
  reviewed_by TEXT REFERENCES users(id)
);
CREATE TABLE IF NOT EXISTS listing_video_chunks (
  listing_id TEXT NOT NULL REFERENCES listing_videos(listing_id) ON DELETE CASCADE,
  part_index INTEGER NOT NULL,
  bytes BLOB NOT NULL,
  PRIMARY KEY(listing_id,part_index)
);
CREATE INDEX IF NOT EXISTS listing_videos_status_idx ON listing_videos(status,uploaded_at);
