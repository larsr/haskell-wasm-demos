# Data served with the satellite pages

- `earth.jpg`: NASA Visible Earth, Blue Marble (land and oceans), public domain, as
  combined on Wikimedia Commons ("Whole world - land and oceans.jpg", 8192×4096), scaled to
  2048×1024.
- `GROUP.json`: orbital elements (OMM JSON) from [CelesTrak](https://celestrak.org/), group
  `GROUP`, downloaded at the time in `info.json`. Used when live data is not asked for or not
  available, and as the fixed input of the benchmarks. CelesTrak's data changes every two hours
  and must not be downloaded more often than that; this snapshot is refreshed by hand.
