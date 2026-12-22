# Possible improvements, to be tried one at a time later

For now the aim is the framework that measures how good a prediction is. This
is the list for later experiments (ablations): change one thing, run
`src/evaluate_all.sh`, compare with `src/summary_history.py`. Choose on
2022-2023; look at 2025 and later only for the final answer.

Sizes are textbook orders of magnitude at about 500 km unless marked
*measured here*. For comparison, drag on GRACE-FO is about 2e-7 m/s2.

## Forces that are missing

| Idea | Size, m/s2 | Expected effect |
|---|---|---|
| Solid-Earth tides | 1e-7 | periodic; better fit to the past day, so a better start |
| Ocean tides | 1e-8 | as above, smaller |
| Winds in the thermosphere | 1e-8 | a headwind w changes drag by 2w/v. *Side wind measured by GRACE-FO, May 2024*: median 43 m/s below 60° latitude, 112 m/s above; over 1000 m/s in the storm. The headwind cannot be measured apart from the density: use a model (HWM14), checked against TU Delft's side wind |
| Albedo and infrared from the Earth | 1e-8 | mostly radial, small |
| General relativity | 1e-8 | nearly constant, mostly absorbed by the fit |
| Satellite shape and attitude (box and panels) | varies | drag and light area change along the orbit; TU Graz has attitude files |
| Moving air and water masses (AOD1B) | 1e-9 | very small |
| Gravity above degree 40 | 1e-8 at 490 km | small; only costs time |

## The air

- Let the drag correction fade back to normal after the cut-off, instead of
  holding it for a week. Predictions made in a storm run ahead afterwards.
- Fit more than 24 hours, or several drag coefficients.
- NRLMSISE-00 with 3-hourly ap (*measured here*: follows the density better,
  positions no better in 2025-2026).
- JB2008: limit its half-yearly term when the solar indices leave the range it
  was made for (*measured here*: a tenth of the true density, July-August 2024).
- Storm cooling: after a large storm, nitric oxide cools the air below normal.
- Newer models: NRLMSIS 2.1, DTM2020.
- Use other satellites' measured drag to correct the model for all satellites
  (as the US Space Force does with HASDM).
- Waves from below (mountains, thunderstorms, volcanoes, tsunamis): real and
  measurable, but too small-scale to matter for a week ahead.

## Input

- Dst, or solar wind measured upstream, for storms in place of Kp/ap.
- SWPC's 27-day and 45-day outlooks for days 4-7, in place of persistence.
- Forecast uncertainty: several predictions with different weather.

## The framework itself

- Manoeuvre detection that also finds cross-track manoeuvres.
- More satellites: TU Graz has some 25 (Sentinel-2/3, TerraSAR-X, MetOp, Jason).
- 2022-2026 in the interactive graphs (now spring 2024 only).
- Others' predictions: public element sets (Space-Track) and laser-ranging
  predictions (NASA Earthdata). Both need an account.
- Earth orientation, Sun and Moon computed here (now tables from Orekit).
