# Status of the Haskell library

Checked against Orekit (app/CheckOrekit.hs, app/CheckSgp4.hs):
- gravity coefficients 1e-16; every force better than 1e-9 relative
- 7 days: Sentinel-6A without drag 2 cm; GRACE-FO with measured density
  1.1 m against Orekit with 60 s steps, 8 mm against Orekit with 5 s steps.
  So the 1.1 m is Orekit's integration error over the uneven density; ours
  does not change with the step.
- our own fit gives the same start (0.1 mm) and drag coefficient (2e-6)
- SGP4 0.02 mm
- Orekit takes a bare date in the gravity file as noon, not midnight.

- density: NRLMSISE-00 9e-14 (given UT1), DTM2000 9e-14, JB2008 2e-13
- whole predictions with each density model (app/Evaluate.hs, 2024-05-10,
  GRACE-FO): within 1 to 16 m of Orekit after 7 days, with errors of 1 to 49 km
  themselves. 50 s for 11 methods, where Orekit took about 6 minutes.

Geometric algebra (app/CompareGeometric.hs), against the vector version:
- same forces, also to better than 1e-9 relative to Orekit; same orbit to
  2 mm after a day
- lines of code: five forces and gravity 92 -> 47; the algebra itself 56
  against 55 for vectors. 1.5 times slower.
- where the gain comes from: gravity 48 -> 20 (each pattern one complex
  number; order -1 as the mirror image of order 1), shadow 28 -> 16 (stretch
  the Earth into a ball, turn with a rotor). Neither idea needs the algebra,
  but it suggested both.
- the orbit as a spinor (r = U e1 U~, U'' = E/2 U): no better for nearly
  circular orbits. For an orbit of eccentricity 0.8 with 40 steps per turn, the
  error after a day is 4 m instead of 8,700 km.

Found on the way:
- JB2008 gives a tenth of the measured density in July-August 2024: its
  half-yearly term is an extrapolation when F10 - 0.7 S10 - 0.04 M10 (81-day
  means) exceeds about 70, and it reached 90.
- NRLMSISE-00 follows the density better with 3-hourly ap than with Orekit's
  daily ap, but positions (2025-2026) are no better. In general the ranking by
  density does not carry over to the ranking by position (src/summary_history.py).
- F10.7 in CelesTrak's file has days spoilt by flares (2005-09-10: 708).

Next:
1. Earth orientation and Sun/Moon positions (now tables from Orekit)
2. reading the TU Graz files directly
3. the page's data from Evaluate, so that an improvement shows up as one more method
