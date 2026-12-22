{-# LANGUAGE ViewPatterns #-}

-- | JB2008, the Jacchia-Bowman 2008 model of the density of the upper air.
--
-- The air at satellite heights is thin enough that each gas settles on its
-- own, as if the others were not there: the heavy ones sink, the light ones
-- remain on top. How fast each thins out with height depends on its weight,
-- gravity and the temperature. So the model works in three steps:
--
-- 1. Find the temperature far up (500 km and above, where it no longer
--    changes with height) from the Sun's activity, the local time of day,
--    the latitude, and magnetic storms. This is where nearly all the skill
--    and nearly all the fitted numbers are.
-- 2. That gives the temperature at every height. Integrate upwards from
--    90 km, where density and temperature are taken to be always the same:
--    as one well-mixed gas to 105 km, and gas by gas from there.
-- 3. Correct the result for the season, and for heights above 1000 km.
--
-- The model is by B. R. Bowman, W. K. Tobiska, F. A. Marcos, C. Y. Huang,
-- C. S. Lin and W. J. Burke, "A New Empirical Thermospheric Density Model
-- JB2008 Using New Solar and Geomagnetic Indices", AIAA 2008-6438; equation
-- numbers below are from there. Steps 2 and 3 go back to L. G. Jacchia's
-- models of 1970 and 1971. This is a port of the version in Orekit
-- (JB2008 and AbstractJacchiaBowmanModel; CS GROUP, Apache 2.0), translated
-- there from Bowman's Fortran by F. Maussion and P. Parraud.
module Predictions.Density.Jb2008 (Input (..), density) where

import Geometry.Ellipsoid (Place (..))
import Time (UtcTime (..), dayOfYear, modifiedJulianDay)
import Predictions.SolarIndices (Indices (..))

data Input = Input
  { moment :: !UtcTime
  , place :: !Place
  , sunLongitude, sunLatitude :: !Double
    -- ^ Where the Sun stands, in the same frame as the place (radians). The
    -- papers use right ascension and declination. Only the difference in
    -- longitude matters, so the Earth-fixed frame does as well, and that is
    -- what Orekit uses. Its latitude of the Sun is the geodetic one, up to
    -- 1.4e-7 rad from the declination, which changes the density by 1e-8.
  , indices :: !Indices
  } deriving Show

-- | Density of the air in kg/m³. The model starts at 90 km: below that the
-- answer is NaN.
density :: Input -> Double
density input
  | h < 90 = 0 / 0
  | otherwise = massDensity (farTemperature input h) h
      * 10 ** (seasonAndLatitude time lat h + halfYearly time (indices input) h)
      * highCorrection (f10Mean (indices input)) h
  where
    h = height (place input) / 1000
    lat = latitude (place input)
    time = moment input

-- All heights below are in km and temperatures in K.

--------------------------------------------------------------------------
-- 1. The temperature far up

-- | The temperature that the air at this place tends to with height. The
-- height h still matters through 'timeOfDay'.
farTemperature :: Input -> Double -> Double
farTemperature input h =
  nightly ix * (1 + 0.31 * dayBulge lat (sunLatitude input) hourAngle)
    + dTc ix
    + timeOfDay (f10 ix) dayFraction lat h
  where
    ix = indices input
    lat = latitude (place input)
    hourAngle = longitude (place input) - sunLongitude input
    -- local solar time, from 0 (midnight) to 1
    dayFraction = let x = hourAngle / (2 * pi) + 0.5 in x - fromIntegral (floor x :: Int)

-- | The lowest temperature around the globe, from the Sun's activity
-- (equation 14). The slow part is a mix of two means, with less of F10 when
-- the Sun is quiet; then come the day's departures from each mean.
nightly :: Indices -> Double
nightly ix = 392.4 + 3.227 * slow
  + 0.298 * (f10 ix - f10Mean ix)
  + 2.259 * (s10 ix - s10Mean ix)
  + 0.312 * (m10 ix - m10Mean ix)
  + 0.178 * (y10 ix - y10Mean ix)
  where
    slow = w * f10Mean ix + (1 - w) * s10Mean ix
    w = min 1 ((f10Mean ix / 240) ** 0.25)

-- | How far into the warm side of the Earth a place lies, from 0 to 1
-- (equations 15-17). The warmest spot is at the Sun's latitude, and
-- trails the Sun by about two hours.
dayBulge :: Double -> Double -> Double -> Double
dayBulge lat sunLat hourAngle = night + (day - night) * abs (cos (tau / 2)) ^ (3 :: Int)
  where
    day = cos (abs (lat - sunLat) / 2) ** 2.5
    night = sin (abs (lat + sunLat) / 2) ** 2.5
    tau = hourAngle - 0.64577182 + 0.10471976 * sin (hourAngle + 0.75049158)

-- | A correction to the temperature by local time (t, from 0 to 1),
-- latitude, height, and F10. Two fits, one around 200 km and one for
-- 300-600 km, are joined smoothly to each other and to zero at 120 and
-- 800 km.
timeOfDay :: Double -> Double -> Double -> Double -> Double
timeOfDay f10Now t lat h
  | h < 120 = 0
  | h <= 200 = joined (0, 0) (low, lowSlope) ((h - 120) / 80)
  | h <= 240 = low + lowSlope * (h - 200) / 50
  -- lowSlope is per 50 km and highSlope per 100 km. Orekit (and Bowman's
  -- Fortran before it) puts them as they are into the joins over 80 and 60
  -- km, so the curve has small kinks at 200, 240 and 300 km. Kept.
  | h <= 300 = joined (low + 0.8 * lowSlope, lowSlope) (high 3, highSlope) ((h - 240) / 60)
  | h <= 600 = high (h / 100)
  | h <= 800 = joined (high 6, 2 * highSlope) (0, 0) ((h - 600) / 200)
  | otherwise = 0
  where
    flux = (f10Now - 100) / 100
    c = cos lat
    fluxWave = flux * poly [-5.12114909, -69.3003609, 203.716701, 703.316291, -1943.49234, 1106.51308] t

    -- at 200 km, and its change over the next 50 km
    low = 11.0234982
      + c * t * poly [148.881951, -751.640284, 637.876542] t
      + flux * c * poly [12.7093998, -21.2825156, 2.75555432] t
    lowSlope = -15.5986211 + fluxWave
      + c * t * poly [-220.835117, 1432.56989, -3184.81844, 3289.81513, -1353.32119] t
      + c * (19.9956489 + flux * poly [-12.7093998, 21.2825156, -2.75555432] t)

    -- a straight line in height, here in units of 100 km
    high x = -4.57512297 + fluxWave
      + c * (t * poly [-174.378996, 1885.94601, -7093.71517, 9224.54523, -3845.08073] t
             + 36.1416936)
      + x * highSlope
    highSlope = c * poly [-6.45841789, 40.9703319, -482.00656, 1818.70931, -2373.89204, 996.703815] t

--------------------------------------------------------------------------
-- 2. From temperature to density

-- | The temperature at every height, given the temperature far up. It is
-- 183 K at 90 km, bends at 125 km, and levels off above (equations 9-13).
-- The middle of the profile moves with the temperature far up.
profile :: Double -> Double -> Double
profile far = \z -> let d = z - 125 in
  if d <= 0
    then bend + slope * d * (1 + d * d * (-7.3039742e-4 - 9.8204695e-6 * d))
    else bend + reach * atan (slope / reach * d * (1 + 4.5e-6 * d * d * sqrt d))
  where
    bend = 444.3807 + 0.02385 * far - 392.8292 * exp (-0.0021357 * far)
    slope = 0.054285714 * (bend - 183)
    reach = (far - bend) / (pi / 2)
{-# INLINE profile #-}

-- | Density (kg/m³) at height h, before the seasonal corrections, where the
-- air far up has the given temperature.
massDensity :: Double -> Double -> Double
massDensity far h
  | h <= 105 = mass base + weightH * negligible / avogadro
  | otherwise = mass (map settled base) + weightH * hydrogen / avogadro
  where
    temp = profile far
    foot = min h 105
    mass gases = sum [ weight g * number g | g <- gases ] / avogadro

    -- Up to 105 km the winds keep the air mixed, though oxygen molecules
    -- already split (which is why the mean weight changes). Equation 5.
    mixed = 3.46e-6 * meanWeight foot * temp 90 / (meanWeight 90 * temp foot)
      * exp (-(climb 0.010 (\z -> meanWeight z * gravity z / temp z) 90 foot / gasConstant))

    -- Split into gases (equations 2-4), as numbers of molecules per m³.
    -- With the composition of the air at the ground there would be `whole`
    -- molecules; the `present` ones are more, as O2 has split into 2 O.
    whole = avogadro * mixed / 28.960
    present = avogadro * mixed / meanWeight foot
    base =
      [ Gas 28.0134 0 (0.78110 * whole) -- N2
      , Gas 31.9988 0 (1.20955 * whole - present) -- O2
      , Gas 15.9994 0 (2 * (present - whole)) -- O
      , Gas 39.9480 0 (9.3400e-3 * whole) -- Ar
      , helium
      ]
    helium = Gas 4.0026 (-0.38) (1.2890e-5 * whole)
    negligible = number helium * exp (-25) -- hydrogen, below 105 km

    -- Above, each gas on its own (equation 6). What lies between two
    -- heights, weighed by gravity and temperature, decides the thinning.
    settled (Gas w a n) =
      Gas w a (n * (temp foot / temp h) ** (1 + a) * exp (-(w * (toMiddle + beyond) / gasConstant)))
    pull z = gravity z / temp z
    toMiddle = climb 0.025 pull foot (min h 500)
    beyond = if h > 500 then fromMiddle else 0

    -- Hydrogen escapes to space, and so does not build up from below. It is
    -- known at 500 km from the temperature (equation 7), and followed from
    -- there up or down.
    hydrogen = 10 ** ((5.5 * logT - 39.40) * logT + 73.13 + 6)
      * temp 500 / temp h * exp (-(weightH * fromMiddle / gasConstant))
    logT = logBase 10 far
    fromMiddle
      | h > 500 = climb 0.075 pull 500 h
      | otherwise = -(climb 0.025 pull h 500)

-- | Molecular weight (kg/kmol), how strongly it drifts towards warmth (the
-- thermal diffusion coefficient), and number per m³.
data Gas = Gas { weight, _diffusion, number :: !Double }

-- | Molecular weight of hydrogen atoms.
weightH :: Double
weightH = 1.00797

-- | Molecules per kmol. The model's own value, slightly off today's.
avogadro :: Double
avogadro = 6.02257e26

-- | J/K/mol. With heights in km and weights in kg/kmol, the thousands cancel.
gasConstant :: Double
gasConstant = 8.31432

-- | Gravity, m/s² (equation 8).
gravity :: Double -> Double
gravity z = 9.80665 / (1 + z / 6356.766) ^ (2 :: Int)

-- | Mean molecular weight of the mixed air, 90-105 km (equation 1).
meanWeight :: Double -> Double
meanWeight z = poly [28.15204, -8.5586e-2, 1.2840e-4, -1.0056e-5, -1.0210e-5, 1.5044e-6, 9.9826e-8] (z - 100)

-- | The integral of f from height a up to b. Each step raises the height by
-- the same factor, at most about (1 + ratio), and uses Boole's rule.
climb :: Double -> (Double -> Double) -> Double -> Double -> Double
climb ratio f a b = go n a (f a) 0
  where
    n = floor (logRise / ratio) + 1 :: Int
    logRise = log (b / a)
    factor = exp (logRise / fromIntegral n)
    go :: Int -> Double -> Double -> Double -> Double
    go 0 _ _ acc = acc
    go k z0 f0 acc = go (k - 1) z4 f4 (acc + part)
      where
        z4 = factor * z0
        d = (z4 - z0) / 4
        f4 = f z4
        part = d * 2 / 45 * (7 * (f0 + f4) + 32 * (f (z0 + d) + f (z0 + 3 * d)) + 12 * f (z0 + 2 * d))
{-# INLINE climb #-}

--------------------------------------------------------------------------
-- 3. Seasons, and great heights

-- | Summer and winter (equation 24), as a power of ten. Strongest at
-- 110 km, opposite in the two hemispheres.
seasonAndLatitude :: UtcTime -> Double -> Double -> Double
seasonAndLatitude (UtcTime (modifiedJulianDay -> day) sec) lat h =
  0.02 * d * exp (-0.045 * d) * sin (2 * pi * years + 1.72) * sin lat * abs (sin lat)
  where
    d = h - 90
    years = (fromIntegral (day - 36204) + sec / 86400) / 365.2422

-- | The whole globe's air is densest in April and October and thinnest in
-- July and January (equation 23), as a power of ten. How much depends on
-- height, and both size and shape on the Sun's activity.
halfYearly :: UtcTime -> Indices -> Double -> Double
halfYearly time ix h
  | h < 2000 = max 1e-6 size * shape
  | otherwise = 0
  where
    size = 0.2689 + a * (-0.01176 + z * (0.02782 - 0.02782 * z + 3.470e-4 * a))
    z = h / 1000
    a = f10Mean ix - 0.70 * s10Mean ix - 0.04 * m10Mean ix

    shape = wave (-0.3633) 0.08506 0.2401 (-0.1897) (-0.2554)
      + b * wave (-0.01790) 5.650e-4 (-6.407e-4) (-3.418e-3) (-1.252e-3)
    b = f10Mean ix - 0.75 * s10Mean ix - 0.37 * m10Mean ix
    wave c0 s1 c1 s2 c2 = c0 + s1 * sin t + c1 * cos t + s2 * sin (2 * t) + c2 * cos (2 * t)
    t = 2 * pi * (fromIntegral (dayOfYear (utcDay time) - 1) + utcSecond time / 86400) / 365

-- | Above 1000 km the model is corrected by a factor, linear in height from
-- 1500 km and joined smoothly to 1 at 1000 km.
highCorrection :: Double -> Double -> Double
highCorrection f10Slow h
  | h < 1000 = 1
  | h < 1500 = joined (1, 0) (line 1500, 500 * slope) ((h - 1000) / 500)
  | otherwise = line h
  where
    line x = 0.22 - 0.002 * f10Slow + slope * x
    slope = 0.00115 - 2.11e-6 * f10Slow

--------------------------------------------------------------------------
-- Curves

-- | A polynomial, from the constant term up.
poly :: [Double] -> Double -> Double
poly cs x = foldr (\c rest -> c + x * rest) 0 cs
{-# INLINE poly #-}

-- | The cubic through two points with given slopes: (value, slope) at 0 and
-- at 1, where u runs from 0 to 1.
joined :: (Double, Double) -> (Double, Double) -> Double -> Double
joined (v0, s0) (v1, s1) u = v0 + u * (s0 + u * (c + u * d))
  where
    c = 3 * (v1 - v0) - 2 * s0 - s1
    d = v1 - v0 - s0 - c
