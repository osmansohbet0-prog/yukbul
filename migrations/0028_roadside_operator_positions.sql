-- Yol yardım canlı operatör konumları (web sitesi ve mobil uygulama ortak sistemi).
-- Yalnızca operatörün kendi paylaştığı konumlar; 3 dakika içinde sona erer.
CREATE TABLE IF NOT EXISTS roadside_operator_positions (
 user_id TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
 listing_id TEXT NOT NULL REFERENCES listings(id) ON DELETE CASCADE,
 latitude REAL NOT NULL CHECK(latitude BETWEEN -90 AND 90),
 longitude REAL NOT NULL CHECK(longitude BETWEEN -180 AND 180),
 accuracy_meters REAL CHECK(accuracy_meters IS NULL OR (accuracy_meters >= 0 AND accuracy_meters <= 5000)),
 updated_at INTEGER NOT NULL,
 expires_at INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_roadside_positions_expiry ON roadside_operator_positions(expires_at);

