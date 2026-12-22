-- | The frames positions near the Earth are given in.
module Space.Frame
  ( Gcrf, Teme, EarthFixed
  , earthTurn, siderealAngle
  , wgs84, GroundPoint (..), overGround
  ) where

import Geometry.Ellipsoid (Place (..), geodetic)
import Quantity
import Geometry.Frame
import Space.Sgp4 (gstime)
import Time (Instant, julianDateUtc)

-- | Centred on the Earth, with the axes fixed among distant galaxies (the
-- Geocentric Celestial Reference Frame of the IERS): the frame precise
-- predictions integrate the motion in.
data Gcrf

-- | Centred on the Earth, with the axes kept still among the stars (the
-- true equator and the mean equinox of the date): the frame SGP4 gives
-- positions in.
data Teme

-- | Centred on the Earth and turning with it: x towards longitude 0 on the
-- equator, z towards the North Pole (the ITRF, or close to it: from TEME
-- the turn here leaves out the wandering of the pole, some metres).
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

-- | Where on the Earth something is over, and how high.
data GroundPoint = GroundPoint { latitude, longitude :: !Angle, height :: !Length }

-- | Latitude, longitude and height above the WGS-84 ellipsoid, of an
-- Earth-fixed position whose coordinates are in the unit given (as SGP4
-- gives km, and the predictions m): overGround (kilometres 1) p.
overGround :: Length -> In EarthFixed -> GroundPoint
overGround unit (In v) = GroundPoint (radians lat) (radians lon) (metres (h * inMetres unit))
  where
    (aKm, f) = wgs84
    Place lat lon h = geodetic (aKm * 1000 / inMetres unit) f v
