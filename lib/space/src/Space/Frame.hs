-- | The frames positions near the Earth are given in.
module Space.Frame
  ( Teme, EarthFixed
  , earthTurn, siderealAngle
  , wgs84, placeOver
  ) where

import Geometry.Ellipsoid (Place, geodetic)
import Geometry.Frame
import Space.Sgp4 (gstime)
import Time (Instant, julianDateUtc)

-- | Centred on the Earth, with the axes kept still among the stars (the
-- true equator and the mean equinox of the date): the frame SGP4 gives
-- positions in.
data Teme

-- | Centred on the Earth and turning with it: x towards longitude 0 on the
-- equator, z towards the North Pole.
data EarthFixed

-- | How far the Earth has turned (Greenwich mean sidereal time, radians),
-- taking UT1 to be UTC (they differ by less than a second).
siderealAngle :: Instant -> Double
siderealAngle = gstime . julianDateUtc

-- | From the frame of the stars to the Earth's, at an instant.
earthTurn :: Instant -> Turn Teme EarthFixed
earthTurn = aboutZ . siderealAngle

-- | The ellipsoid of the World Geodetic System 1984: equatorial radius (km)
-- and flattening.
wgs84 :: (Double, Double)
wgs84 = (6378.137, 1 / 298.257223563)

-- | Latitude and longitude (radians) and height (km) above the WGS-84
-- ellipsoid, of an Earth-fixed position in km.
placeOver :: In EarthFixed -> Place
placeOver (In v) = geodetic a f v where (a, f) = wgs84
