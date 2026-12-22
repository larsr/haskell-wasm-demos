-- | Roughly where the Sun is (within about 0.02°), good enough for telling
-- day from night. The prediction itself uses a precise position.
module Orbit.Sun (sunOverEarth) where

import Orbit.Place (Moment (..))
import Orbit.Vec

-- | Unit vector towards the Sun in the Earth-fixed frame. From the low
-- precision formulas in the Astronomical Almanac.
sunOverEarth :: Moment -> V3
sunOverEarth (Moment day sec) = V3 (cos ra * cos dec) (sin ra * cos dec) (sin dec)
  where
    d = fromIntegral (day - 51544) - 0.5 + sec / 86400 -- days since J2000
    rad = (* (pi / 180))
    anomaly = rad (357.529 + 0.98560028 * d)
    -- how far the Sun has come along the ecliptic, and the ecliptic's tilt
    along = rad (280.459 + 0.98564736 * d + 1.915 * sin anomaly + 0.020 * sin (2 * anomaly))
    tilt = rad (23.439 - 0.00000036 * d)
    turned = rad (280.46061837 + 360.98564736629 * d) -- of the Earth
    ra = atan2 (cos tilt * sin along) (cos along) - turned
    dec = asin (sin tilt * sin along)
