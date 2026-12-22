{-# LANGUAGE RecordWildCards #-}

-- | Air density from the DTM2000 model (Drag Temperature Model).
--
-- S. Bruinsma, G. Thuillier, F. Barlier, "The DTM-2000 empirical
-- thermosphere model with new data assimilation and constraints at lower
-- boundary: accuracy and properties", Journal of Atmospheric and
-- Solar-Terrestrial Physics 65 (2003) 1053-1070. Ported from Orekit's
-- DTM2000.java (Apache License 2.0), which Fabien Maussion translated from
-- the Fortran of R. Biancale and S. Bruinsma.
--
-- The model has two layers:
--
-- * Physics gives the profile with height. Above 120 km the gases no longer
--   mix: each thins out by its own weight, the light ones slowest, in air
--   whose temperature levels off to a constant far up ('density').
--
-- * Measurements give the rest. The far temperature, the temperature and its
--   slope at 120 km, and the amount of each gas there, all vary with place,
--   time and the Sun by one and the same formula ('variation'), each with
--   its own column of some 90 fitted coefficients.
module Predictions.Density.Dtm
  ( Input (..), input, localTime
  , density
  ) where

import Data.Array.Unboxed ((!))
import Predictions.Density.DtmTables
import Geometry.Ellipsoid (Place (..))
import Time (UtcTime (..), dayOfYear)
import Geometry.Vector (V3 (..))
import Predictions.Weather (Weather, fluxMean, fluxNow, kpNow, kpToday)

data Input = Input
  { day :: !Int -- ^ day of the year, from 1
  , place :: !Place
  , hour :: !Double -- ^ local solar time, 0 to 24; the Sun is highest at 12
  , f107, f107Mean :: !Double -- ^ F10.7 now, and averaged over 81 days
  , kp, kpDay :: !Double -- ^ Kp now, and averaged over a day, 0 to 9
  }

-- | The input for a moment, a place, and the local time there.
input :: Weather -> UtcTime -> Place -> Double -> Input
input w m p h = Input
  { day = dayOfYear (utcDay m), place = p, hour = h
  , f107 = fluxNow w m, f107Mean = fluxMean w m
  , kp = kpNow w m, kpDay = kpToday w m }

-- | Local solar time in hours: the angle around the Earth's axis from the
-- Sun to the place, where 15° is an hour. From the position of the Sun and
-- of the place, both Earth-fixed.
localTime :: V3 Double -> V3 Double -> Double
localTime (V3 sx sy _) (V3 x y _) = 12 + 12 / pi * atan2 (sx * y - sy * x) (sx * x + sy * y)

-- | Air density in kg/m³. Not meant for heights below 120 km.
density :: Input -> Double
density inp = 1000 * sum -- from g/cm³
  [ gas 1 (-0.40) 1.6606e-24 hydrogen False
  , gas 4 (-0.38) 6.6423e-24 helium False
  , gas 16 0 26.569e-24 oxygen True
  , gas 28 0 46.4958e-24 nitrogen2 True
  , gas 32 0 53.1381e-24 oxygen2 True
  ]
  where
    s = setting inp
    season = seasonOf (day inp)

    -- The temperature rises from t0 at 120 km towards tFar, quickly at first:
    -- T = tFar - (tFar - t0) exp(-steep z).
    tFar = tempInf ! 1 * (1 + variation s 1 True tempInf)
    t0 = temp120 ! 1 + variation s season False temp120
    slope = slope120 ! 1 + variation s season False slope120
    steep = slope / (tFar - t0) -- per km
    t = tFar - (tFar - t0) * exp (-steep * z)

    -- Height above 120 km, shrunk so that gravity can be taken as constant
    -- (geopotential height).
    km = height (place inp) / 1000
    z = (km - base) * (polarRadius + base) / (polarRadius + km)
    base = 120
    polarRadius = 6356.77
    gravity = 980.665 / (1 + base / polarRadius) ^ (2 :: Int) -- at 120 km, cm/s²
    gasConstant = 831.4 -- 10⁵ erg/(mol K), the 10⁵ for km in cm

    -- One gas in balance between its weight and its pressure: g/cm³ from
    -- the molar mass, the thermal diffusion (light gases drift towards the
    -- heat), the mass of a particle in g, and the coefficients.
    gas molar diffusion mass column coupled =
      mass * column ! 1 * exp (variation s 1 coupled column
                               + (1 + diffusion + weight) * log (t0 / t) - weight * steep * z)
      where weight = molar * gravity / (steep * gasConstant * tFar)

-- | Some coefficients change sign with the season: 1 in the northern summer,
-- -1 in the winter, and a straight line between them in spring and autumn.
seasonOf :: Int -> Double
seasonOf d
  | d < 59 || d > 284 = -1
  | d < 100 = fromIntegral (d - 59) / 20 - 1
  | d < 244 = 1
  | otherwise = 1 - fromIntegral (d - 244) / 20

-- | Everything in the formula that is the same for all columns.
data Setting = Setting
  { p10, p20, p30, p40, p50, p60 :: !Double -- ^ Legendre functions of the latitude:
  , p11, p21, p31, p41, p51 :: !Double      --   the first digit is the degree, the
  , p22, p32, p42, p52, p62, p33 :: !Double --   second the order
  , m20, m40 :: !Double -- ^ the same, of the latitude from the magnetic pole
  , cosLon, sinLon :: !Double
  , cos1, sin1, cos2, sin2, cos3, sin3 :: !Double -- ^ of 1, 2, 3 times the local time
  , yearDay :: !Double
  , jump, level :: !Double -- ^ F10.7 over its mean, and the mean over 150
  , storm, stormDay :: !Double -- ^ Kp now, and over a day
  }

setting :: Input -> Setting
setting Input { place = Place lat lon _, .. } = Setting {..}
  where
    c = sin lat; c2 = c * c; c4 = c2 * c2 -- cosine of the angle from the pole
    s = cos lat; s2 = s * s
    p10 = c
    p20 = 1.5 * c2 - 0.5
    p30 = c * (2.5 * c2 - 1.5)
    p40 = 4.375 * c4 - 3.75 * c2 + 0.375
    p50 = c * (7.875 * c4 - 8.75 * c2 + 1.875)
    p60 = (5.5 * c * p50 - 2.5 * p40) / 3
    p11 = s
    p21 = 3 * c * s
    p31 = s * (7.5 * c2 - 1.5)
    p41 = c * s * (17.5 * c2 - 7.5)
    p51 = s * (39.375 * c4 - 26.25 * c2 + 1.875)
    p22 = 3 * s2
    p32 = 15 * c * s2
    p42 = s2 * (52.5 * c2 - 7.5)
    p52 = 3 * c * p42 - 2 * p32
    p62 = 2.75 * c * p52 - 1.75 * p42
    p33 = 15 * s * s2

    -- the magnetic pole, at 79° N, 71° W
    cm = s * 0.19081 * cos (lon + 1.2392) + c * 0.98163
    cm2 = cm * cm
    m20 = 1.5 * cm2 - 0.5
    m40 = 4.375 * cm2 * cm2 - 3.75 * cm2 + 0.375

    cosLon = cos lon; sinLon = sin lon
    cos1 = cos (hour * pi / 12); sin1 = sin (hour * pi / 12)
    cos2 = cos1 * cos1 - sin1 * sin1; sin2 = 2 * cos1 * sin1
    cos3 = cos2 * cos1 - sin2 * sin1; sin3 = sin2 * cos1 + cos2 * sin1

    yearDay = fromIntegral day
    jump = f107 - f107Mean; level = f107Mean - 150
    storm = kp; stormDay = kpDay

-- | How far a quantity is from its average, by the fitted coefficients in
-- its column. (Coefficient 1 is the average itself, used in 'density'.)
--
-- Each line is a cause, as a function of latitude. If coupled, the changes
-- with the hour, the date and the longitude grow with the Sun's activity.
-- (Orekit's comments count helium as coupled, but its code does not.)
variation :: Setting -> Double -> Bool -> Column -> Double
variation Setting {..} season coupled column =
  sunlight + latitude' + storms + rhythm * (if coupled then 1 + sunlight else 1)
  where
    a i = column ! i

    sunlight = jump * (a 4 + a 5 * jump + a 82 * p10 + a 83 * p20 + a 84 * p30)
             + level * (a 6 + a 69 * level + a 85 * p20 + a 86 * p30 + a 87 * p40)
    latitude' = a 2 * p20 + a 3 * p40 + a 79 * p60 + season * (a 74 * p10 + a 77 * p30 + a 78 * p50)
    storms = rising storm (a 7 + a 8 * m20 + a 68 * m40) (a 60 + a 61 * m20) (a 75)
           + rising stormDay (a 64 + a 65 * m20 + a 72 * m40) (a 66 + a 73 * m20) (a 76)
    rising k once twice fourth = k * (once + k * (twice + k * k * fourth))

    rhythm = symmetric + lopsided + daily + halfDaily + thirdDaily + continents
    -- the year, alike in both hemispheres (the distance to the Sun)
    symmetric = wave 1 11 * (a 9 + a 10 * p20) + wave 2 14 * (a 12 + a 13 * p20)
    -- the year, opposite in the two hemispheres (the seasons)
    lopsided = annual * (a 15 * p10 + a 16 * p30 + a 17 * p50
                         + storm * (a 40 * p10 + a 41 * p30 + a 42 * p50))
             + wave 2 20 * (a 19 * p10 + a 39 * p30 + a 59 * p50)
    -- day and night
    daily = cos1 * (bulge 21 + annual * (a 24 * p11 + a 25 * p21) + storm * bulge 43)
          + sin1 * (bulge 26 + annual * (a 29 * p11 + a 30 * p21) + storm * bulge 46)
    bulge i = a i * p11 + a (i + 1) * p31 + a (i + 2) * p51
    halfDaily = cos2 * (a 31 * p22 + a 37 * p42 + a 92 * p62 + annual * a 32 * p32
                        + season * (a 88 * p32 + a 90 * p52))
              + sin2 * (a 33 * p22 + a 38 * p42 + a 93 * p62 + annual * a 34 * p32
                        + season * (a 89 * p32 + a 91 * p52))
    thirdDaily = p33 * (a 35 * cos3 + a 36 * sin3)
    continents = cosLon * around 49 + sinLon * around 54
    around i = a i * p11 + a (i + 1) * p21 + a (i + 2) * p31 + a (i + 3) * p41 + a (i + 4) * p51

    -- one or two waves a year, at their highest on the day in coefficient i
    annual = wave 1 18
    wave n i = cos (n * 0.017214206 * (yearDay - a i)) -- 2π/365, as rounded in the original
