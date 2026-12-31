-- One row per day (UTC) and thing counted. kind is "download" (a package) or "check" (a
-- package manager looking for updates, which has no package or version).
CREATE TABLE counts (
  day TEXT NOT NULL,
  kind TEXT NOT NULL,
  format TEXT NOT NULL,
  package TEXT NOT NULL,
  version TEXT NOT NULL,
  arch TEXT NOT NULL,
  count INTEGER NOT NULL,
  PRIMARY KEY (day, kind, format, package, version, arch)
) WITHOUT ROWID;
