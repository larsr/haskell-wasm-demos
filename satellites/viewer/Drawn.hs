-- | How the viewer moves a satellite on between two computations with SGP4.
-- The graphics card does the same (movedOn in the shader in Main.hs).
module Drawn (movedOn, mu) where

import Geometry.Vector

-- | The Earth's gravitational parameter in km³/min², the WGS-72 value that
-- SGP4 uses.
mu :: Double
mu = 398600.8 * 3600

-- | Where a satellite is dt minutes later, from its position (km) and
-- velocity (km per minute) then: along the ellipse it would follow if the
-- Earth were a point (Kepler's laws, solved for the change of the eccentric
-- anomaly by Newton's method).
--
-- Against SGP4, over a sample of the catalogue (test/Drawn.hs): 0.1 km
-- after a minute, 1 km after 5 and 30 km after 30 minutes (99%); the
-- flattening of the Earth moves the satellite off the ellipse. A straight
-- line instead is 16 km off after a minute and 400 km after 5. Correcting
-- for the average rate at which SGP4 turns the orbit only helps after an
-- orbit or more, and makes the first minutes worse.
movedOn :: V3 Double -> V3 Double -> Double -> V3 Double
movedOn p v dt
  | r < 1 || a <= 0 = p ^+^ dt *^ v
  | otherwise = (1 - a / r * 2 * h * h) *^ p ^+^ (dt - eMinusSin / n) *^ v
  where
    r = norm p
    a = 1 / (2 / max r 1 - dot v v / mu) -- semi-major axis
    n = sqrt (mu / (a * a * a)) -- mean motion, radians per minute
    c0 = 1 - r / a
    s0 = dot p v / sqrt (mu * a)
    m = n * dt
    e = iterate newton m !! 12
    newton x = x - max (-1) (min 1 ((x - c0 * sin x + s0 * (1 - cos x) - m) / (1 - c0 * cos x + s0 * sin x)))
    -- 1 - cos e and e - sin e without subtracting nearly equal numbers,
    -- which in the graphics card's single precision would lose most digits
    h = sin (0.5 * e)
    e2 = e * e
    eMinusSin
      | abs e < 0.2 = e * e2 * (1 / 6 - e2 * (1 / 120 - e2 / 5040))
      | otherwise = e - sin e
