ALTER TABLE listings ADD COLUMN google_maps_url TEXT;

CREATE TABLE IF NOT EXISTS roadside_business_profiles (
  listing_id TEXT PRIMARY KEY REFERENCES listings(id) ON DELETE CASCADE,
  google_maps_url TEXT NOT NULL,
  latitude REAL NOT NULL CHECK(latitude BETWEEN -90 AND 90),
  longitude REAL NOT NULL CHECK(longitude BETWEEN -180 AND 180),
  verified_by TEXT NOT NULL REFERENCES users(id),
  verified_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS roadside_business_profiles_coords_idx
  ON roadside_business_profiles(latitude, longitude);
