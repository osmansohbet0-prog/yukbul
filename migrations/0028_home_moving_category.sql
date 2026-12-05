-- Add the new moving service without changing the legacy category constraint or existing listings.
ALTER TABLE listings ADD COLUMN marketplace_category TEXT CHECK(marketplace_category IS NULL OR marketplace_category='home_moving');
CREATE INDEX IF NOT EXISTS listings_marketplace_category_idx ON listings(marketplace_category,city,status);
