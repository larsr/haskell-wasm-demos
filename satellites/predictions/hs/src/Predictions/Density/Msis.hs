{-# LANGUAGE StrictData #-}

-- | Air density from NRLMSISE-00, an empirical model fitted to satellite,
-- rocket and radar measurements, from the ground to about 1000 km.
--
-- The model was made by Mike Picone, Alan Hedin and Doug Drob (US Naval
-- Research Laboratory, 2001: J. Geophys. Res. 107(A12), 1468). This version
-- follows the Java one in Orekit (Apache 2.0) by Pascal Parraud, which comes
-- from the C version by Dominik Brodowski.
--
-- How it works: the model knows the temperature and the amount of each gas
-- at 120 km, and the temperature far above. Each of these is an average
-- times a 'variation' with season, place, local time, sunlight and magnetic
-- activity. From 120 km and up each gas thins out on its own, by its weight
-- ('settled'). Lower down the winds stir the gases together ('mixed'), and
-- the two are blended. Below 72.5 km the air has the same mixture everywhere.
--
-- Inside this module heights are in km, latitude and longitude in degrees
-- and densities in particles per cm³, as the coefficients are.
module Predictions.Density.Msis
  ( Input (..), density
  , Activity (..), densityWith
  , Air (..), composition, massDensity
  , apparentTime
  ) where

import Data.Array.Unboxed (UArray, listArray)
import Data.Array.Base (unsafeAt)
import Predictions.Density.MsisTables
import Geometry.Vector (V3 (..))

data Input = Input
  { dayOfYear :: Int 
    -- ^ 1 for January 1st. It is a whole number, so the density jumps at
    -- midnight, by half a percent or so.
  , secondOfDay :: Double
    -- ^ UT. Orekit uses UT1. UTC, at most 0.9 s away, changes the density
    -- by a few parts in 10⁶; but see 'dayOfYear' on what happens at midnight.
  , latitude, longitude :: Double -- ^ geodetic, radians
  , height :: Double -- ^ above the ellipsoid, m
  , localTime :: Double -- ^ hours since midnight by the Sun, see 'apparentTime'
  , f107 :: Double
    -- ^ solar radio flux of the day before. A measurement spoilt by a flare
    -- (700 and more, with an average near 100: 2005-09-10 and 2011-03-08)
    -- gives a negative temperature, and nonsense here and in Orekit alike.
  , f107a :: Double -- ^ the same, averaged over 81 days around today
  , aps :: [Double]
    -- ^ magnetic index ap: the day's average; the 3-hour values now and 3,
    -- 6 and 9 hours ago; the averages over 12-33 and 36-57 hours ago.
    -- Missing ones count as 4, which is quiet.
  } deriving Show

-- | Which magnetic indices to use. Orekit uses the day's average unless told
-- otherwise; the 3-hour values follow a storm more closely.
data Activity = Daily | ThreeHourly
  deriving (Eq, Show)

-- | Density in kg/m³, the same as Orekit's @getDensity@ (gtd7d in Fortran).
density :: Input -> Double
density = densityWith Daily

densityWith :: Activity -> Input -> Double
densityWith activity = massDensity . composition activity

-- | Local time by the true Sun (hours, 0 to 24, 12 when the Sun is highest),
-- from Earth-fixed positions of the Sun and the satellite. Orekit uses this.
-- The model was fitted with mean time instead, UT hours + longitude / 15°,
-- which differs by up to 16 minutes.
apparentTime :: V3 Double -> V3 Double -> Double
apparentTime (V3 sx sy _) (V3 x y _) =
  12 * (1 + atan2 (sx * y - sy * x) (sx * x + sy * y) / pi)

-- | Particles per cm³ of each gas.
data Air = Air { helium, oxygen, nitrogen2, oxygen2, argon, hydrogen, nitrogen, hotOxygen :: Double }
  deriving Show

-- | Total mass, kg/m³.
massDensity :: Air -> Double
massDensity a = 1e6 * 1.66e-27 *
  ( 4 * helium a + 16 * oxygen a + 28 * nitrogen2 a + 32 * oxygen2 a
  + 40 * argon a + hydrogen a + 14 * nitrogen a + 16 * hotOxygen a )

composition :: Activity -> Input -> Air
composition activity input
  | z >= 72.5 = fst (upperAir sky z)
  | otherwise = lowerAir sky z
  where
    sky = skyFrom activity input
    z = height input / 1000

------------------------------------------------------------------------
-- Variations

-- | Everything the variations depend on, worked out once.
data Sky = Sky
  { activityUsed :: Activity
  , ap :: Table
  , day, second, hour, lat, lon :: Double
  , sunlight, sunlightToday :: Double -- ^ average flux above 150, and today's above that
  , legendre :: UArray Int Double -- ^ P_lm of the latitude, at 8 m + l
  , cosLon, sinLon :: Double
  , cos1, sin1, cos2, sin2, cos3, sin3 :: Double -- ^ of once, twice, three times the hour angle
  }

skyFrom :: Activity -> Input -> Sky
skyFrom activity input = Sky
  { activityUsed = activity
  , ap = table (take 7 (aps input ++ repeat 4))
  , day = fromIntegral (dayOfYear input)
  , second = secondOfDay input
  , hour = localTime input
  , lat = latDeg, lon = lonDeg
  , sunlight = f107a input - 150
  , sunlightToday = f107 input - f107a input
  , legendre = legendreAt (perDegree * latDeg)
  , cosLon = cos (perDegree * lonDeg), sinLon = sin (perDegree * lonDeg)
  , cos1 = cos h, sin1 = sin h
  , cos2 = cos (2 * h), sin2 = sin (2 * h)
  , cos3 = cos (3 * h), sin3 = sin (3 * h)
  }
  where
    h = perHour * localTime input
    latDeg = latitude input * 180 / pi
    lonDeg = longitude input * 180 / pi

-- Radians per unit. Rounded in the original, and kept so: the coefficients
-- were published with these.
perDegree, perDay, perHour, perSecond :: Double
perDegree = 1.74533e-2
perDay = 1.72142e-2
perHour = 0.2618
perSecond = 7.2722e-5

-- | Legendre functions P_lm(sin latitude) for m up to 3 and l up to 7, not
-- normalised. For each m they start at l = m and follow from the two before.
legendreAt :: Double -> UArray Int Double
legendreAt latRad = listArray (0, 31) (concat (zipWith column [0 ..] (take 4 diagonal)))
  where
    s = sin latRad; c = cos latRad
    diagonal = scanl (\p m -> (2 * m + 1) * c * p) 1 [0 ..] -- P_mm
    column m pmm = replicate m 0 ++ take (8 - m) (go (fromIntegral m) (fromIntegral m) 0 pmm)
    go :: Double -> Double -> Double -> Double -> [Double]
    go m l before p = p : go m (l + 1) p (((2 * l + 1) * s * p - (l + m) * before) / (l + 1 - m))

-- | A sum over every second l: k_a P_lm + k_b P_(l+2)m + k_c P_(l+4)m, where
-- a, b and c are places in the table of coefficients k.
pattern3 :: Sky -> Table -> Int -> Int -> Int -> Int -> Int -> Double
pattern3 sky k m l a b c = pattern2 sky k m l a b + at k c * plm sky m (l + 4)
{-# INLINE pattern3 #-}

pattern2 :: Sky -> Table -> Int -> Int -> Int -> Int -> Double
pattern2 sky k m l a b = at k a * plm sky m l + at k b * plm sky m (l + 2)
{-# INLINE pattern2 #-}

plm :: Sky -> Int -> Int -> Double
plm sky m l = unsafeAt (legendre sky) (8 * m + l)
{-# INLINE plm #-}

-- | A yearly wave that peaks on the day given by a coefficient, and one with
-- two peaks a year.
yearly, halfYearly :: Sky -> Table -> Int -> Double
yearly sky k i = cos (perDay * (day sky - at k i))
halfYearly sky k i = cos (2 * perDay * (day sky - at k i))

-- | How far a quantity is from its average, as a fraction (or, for the
-- densities, as the logarithm of a factor). The table says which quantity.
-- This one is for 120 km and up; it is called globe7 in the original.
variation :: Sky -> Table -> Double
variation sky k = at k 30 + solar + zonal + seasons + tides + magnetic + longitudes + universal
  where
    two = pattern2 sky k
    three = pattern3 sky k
    p = plm sky
    fa = sunlight sky
    df = sunlightToday sky
    winter = yearly sky k 13 -- swings the other way in the other hemisphere

    today = at k 19 * df + at k 20 * df * df
    solar = at k 19 * df * (1 + at k 59 * fa) + at k 20 * df * df + at k 21 * fa + at k 29 * fa * fa

    zonal = three 0 2 1 2 22 + at k 14 * p 0 2 * fa + at k 26 * p 0 1

    seasons = at k 18 * yearly sky k 31
      + (at k 15 + at k 16 * p 0 2) * halfYearly sky k 17
      + (1 + at k 47 * fa + today) * two 0 1 9 10 * winter
      + at k 37 * p 0 1 * halfYearly sky k 38

    tides = (1 + at k 49 * fa + today) *
      ( (three 1 1 3 4 27 + at k 11 * p 1 2 * winter) * cos1 sky
      + (three 1 1 6 7 28 + at k 12 * p 1 2 * winter) * sin1 sky
      + (two 2 2 5 41 + two 2 3 23 35 * winter) * cos2 sky
      + (two 2 2 8 42 + two 2 3 33 36 * winter) * sin2 sky
      + (at k 39 * p 3 3 + two 3 4 93 46 * winter) * sin3 sky
      + (at k 40 * p 3 3 + two 3 4 94 48 * winter) * cos3 sky )

    -- The same kinds of terms for both choices, but each with its own coefficients.
    magnetic = magneticIndex sky k * case activityUsed sky of
      Daily ->
        three 0 0 32 45 34
        + three 0 1 100 101 102 * winter
        + three 1 1 121 122 123 * atHour 124
        + (1 + at k 120 * p 0 1) * three 1 2 60 61 62 * atLongitude 63
        + three 1 1 115 116 117 * winter * atLongitude 118
        + three 0 1 83 84 85 * atSecond 75
      ThreeHourly ->
        three 0 0 50 96 54
        + three 0 1 125 126 127 * winter
        + three 1 1 128 129 130 * atHour 131
        + (1 + at k 132 * p 0 1) * three 1 2 52 98 67 * atLongitude 97
        + three 1 1 133 134 135 * winter * atLongitude 136
        + three 0 1 55 56 57 * atSecond 58
    atHour i = cos (perHour * (hour sky - at k i))
    atLongitude i = cos (perDegree * (lon sky - at k i))
    atSecond i = cos (perSecond * (second sky - at k i))

    longitudes = (1 + at k 80 * fa) *
      ( (three 1 2 64 65 66 + three 1 1 103 104 105 + three 1 1 109 110 111 * winter) * cosLon sky
      + (three 1 2 90 91 92 + three 1 1 106 107 108 + three 1 1 112 113 114 * winter) * sinLon sky )

    -- waves in UT: the magnetic poles turn with the Earth
    universal =
      (1 + at k 95 * p 0 1) * (1 + at k 81 * fa) * (1 + at k 119 * p 0 1 * winter)
        * three 0 1 68 69 70 * atSecond 71
      + (1 + at k 137 * fa) * three 2 3 76 77 78
        * cos (perSecond * (second sky - at k 79) + 2 * perDegree * lon sky)

-- | The same below 120 km, where only temperatures vary (glob7s in the
-- original). The magnetic index is the one for the temperature at 120 km.
variationBelow :: Sky -> Table -> Double
variationBelow sky k = solar + zonal + seasons + tides + magnetic + longitudes
  where
    two = pattern2 sky k
    three = pattern3 sky k
    p = plm sky
    winter = yearly sky k 13

    solar = at k 21 * sunlight sky

    zonal = three 0 2 1 2 22 + three 0 1 26 14 59

    seasons = three 0 0 18 47 29 * yearly sky k 31
      + three 0 0 15 16 30 * halfYearly sky k 17
      + three 0 1 9 10 20 * winter
      + at k 37 * p 0 1 * halfYearly sky k 38

    tides = (two 1 1 3 4 + at k 11 * p 1 2 * winter) * cos1 sky
      + (two 1 1 6 7 + at k 12 * p 1 2 * winter) * sin1 sky
      + (two 2 2 5 41 + two 2 3 23 35 * winter) * cos2 sky
      + (two 2 2 8 42 + two 2 3 33 36 * winter) * sin2 sky
      + at k 39 * p 3 3 * sin3 sky
      + at k 40 * p 3 3 * cos3 sky

    magnetic = magneticIndex sky pdT120 * case activityUsed sky of
      Daily -> two 0 0 32 45
      ThreeHourly -> two 0 0 50 96

    longitudes =
      ( 1 + p 0 1 * (at k 80 * yearly sky k 81 + at k 85 * halfYearly sky k 86)
          + at k 83 * yearly sky k 84 + at k 87 * halfYearly sky k 88 )
      * ( (three 1 2 64 65 66 + three 1 1 74 75 76) * cosLon sky
        + (three 1 2 90 91 92 + three 1 1 77 78 79) * sinLon sky )

-- | Magnetic activity above the quiet level (ap = 4), as a quantity with
-- these coefficients feels it: strong storms count for less than in
-- proportion, and in the 3-hour case the past fades away, faster near the
-- poles (equation A24 in Hedin's MSIS-86 paper).
magneticIndex :: Sky -> Table -> Double
magneticIndex sky k = case activityUsed sky of
  Daily -> damped (at k 43) (at k 44) 0
  ThreeHourly
    | at k 51 == 0 -> 0 -- the quantity does not depend on it
    | otherwise ->
        (now 1 + now 2 * left 1 + now 3 * left 2 + now 4 * left 3
          + (now 5 * left 4 + now 6 * left 12) * (1 - left 8) / (1 - left 1))
        / (1 + (1 - left 19) / (1 - left 1) * sqrt (left 1))
  where
    damped rate slope i = x + (slope - 1) * (x + (exp (-rate * x) - 1) / rate)
      where x = at (ap sky) i - 4
    now = damped (at k 24) (at k 25)
    -- what is left of it after so many times 3 hours
    left n = min 0.99999 (exp (-10800 * abs (at k 51) / (1 + at k 138 * (45 - abs (lat sky))))) ^ (n :: Int)

------------------------------------------------------------------------
-- Temperature against height

-- | Gravity (cm/s²) at the ground, and the Earth's radius (km) that makes it
-- fall off right with height, both for this latitude.
data Earth = Earth { ground, radius :: Double }

earthAt :: Double -> Earth
earthAt latDeg = Earth g (2 * g / (3.085462e-6 + 2.27e-9 * c) * 1e-5)
  where
    c = cos (2 * perDegree * latDeg)
    g = 980.616 * (1 - 0.0026373 * c)

-- | Gravity over the gas constant, so that a gas of weight w and temperature
-- T thins by a factor e every T / (w 'pull') km.
pull :: Earth -> Double -> Double
pull e z = ground e / (1 + z / radius e) ^ (2 :: Int) / 831.4

-- | Height of the second above the first, in km of constant gravity (that of
-- the first).
rise :: Earth -> Double -> Double -> Double
rise e from z = (z - from) * (radius e + from) / (radius e + z)

-- | What the density at some height depends on, the same for all gases.
data Level = Level
  { cooling :: Double -- ^ log of the temperature at the base over that here
  , column :: Double -- ^ integral of g/(R T) from the base up to here
  }

-- | The density of a gas at a level over that at the base, when gravity holds
-- it in place. Arguments: its weight and its thermal diffusion coefficient
-- (light gases drift towards warm air).
settled :: Double -> Double -> Level -> Double
settled weight diffusion l = exp ((1 + diffusion) * cooling l - weight * column l)

-- | The temperature above 120 km rises from one value there towards another
-- far above. The third number is how fast: the gradient at 120 km (K/km)
-- over the difference.
data Bates = Bates Double Double Double

-- | The height where the rising curve gives way to the layers below.
joint :: Double
joint = 123.435

-- | Temperature and level at a height from 'joint' and up, the base being 120 km.
above :: Earth -> Bates -> Double -> (Double, Level)
above earth (Bates far low s) z = (t, Level c (pull earth 120 / far * (up - c / s)))
  where
    up = rise earth 120 z
    t = far - (far - low) * exp (-s * up)
    c = log (low / t)

-- | One end of a layer: height, temperature, and the gradient there in K per
-- km of constant gravity, that of the layer's top.
data End = End Double Double Double

-- | Below the joint there are three layers, each with fixed heights where the
-- temperature is known. In between, 1/T follows a cubic spline in the depth
-- under the layer's top: this makes the integral in 'column' easy. Fields:
-- height and temperature at the top, and the spline.
data Layer = Layer Double Double [Knot]

-- | A layer from its two ends and the heights and temperatures in between.
layer :: Earth -> End -> [(Double, Double)] -> End -> Layer
layer earth (End zh th gh) between (End zl tl gl) =
  Layer zh th (splineThrough (gh / (th * th)) (gl * q * q / (tl * tl)) nodes)
  where
    nodes = [ (depth earth zh z, 1 / t) | (z, t) <- (zh, th) : between ++ [(zl, tl)] ]
    q = (radius earth + zl) / (radius earth + zh)

depth :: Earth -> Double -> Double -> Double
depth earth from z = -(rise earth from z)

-- | The level at a height in a layer, the base being its top.
within :: Earth -> Layer -> Double -> Level
within earth (Layer zh th knots) z = Level (log (th * y)) (-(pull earth zh * integral))
  where (y, integral) = readSpline knots (depth earth zh z)

-- | First one, then the other, when the second starts where the first ends.
andThen :: Level -> Level -> Level
andThen (Level a b) (Level c d) = Level (a + c) (b + d)

-- | A point on a cubic spline: where, the value and the second derivative.
data Knot = Knot Double Double Double

-- | The cubic spline through these points, with these slopes at its ends.
-- Each second derivative is c times the next one plus u; c and u are found
-- on the way to the last point, the derivatives on the way back.
splineThrough :: Double -> Double -> [(Double, Double)] -> [Knot]
splineThrough slope0 slopeN points = case points of
  (x0, y0) : rest@((x1, y1) : _) ->
    go (-0.5) (3 / (x1 - x0) * ((y1 - y0) / (x1 - x0) - slope0)) (x0, y0) rest
  _ -> []
  where
    go c u (x0, y0) later = Knot x0 y0 (c * next + u) : knots
      where
        next = case knots of { Knot _ _ d : _ -> d; [] -> 0 }
        knots = case later of
          [] -> []
          [(x1, y1)] -> go 0 ((3 / (x1 - x0) * (slopeN - chord x1 y1) - u / 2) / (c / 2 + 1)) (x1, y1) []
          (x1, y1) : rest@((x2, y2) : _) ->
            let part = (x1 - x0) / (x2 - x0)
                p = part * c + 2
                bend = (y2 - y1) / (x2 - x1) - chord x1 y1
            in go ((part - 1) / p) ((6 * bend / (x2 - x0) - part * u) / p) (x1, y1) rest
        chord x1 y1 = (y1 - y0) / (x1 - x0)

-- | The value at x, and the integral from the first knot to x.
readSpline :: [Knot] -> Double -> (Double, Double)
readSpline = go 0
  where
    go total (Knot x0 y0 d0 : rest@(Knot x1 y1 d1 : more)) x
      | x > x1, _ : _ <- more = go (total + area 1) rest x
      | otherwise = (value, total + area b)
      where
        h = x1 - x0
        b = (x - x0) / h
        a = 1 - b
        value = a * y0 + b * y1 + ((a * a * a - a) * d0 + (b * b * b - b) * d1) * h * h / 6
        -- from x0 to the fraction f of the way to x1
        area f = h * ( (1 - g2) * y0 / 2 + f2 * y1 / 2
                     + ((g2 / 2 - (1 + g2 * g2) / 4) * d0 + (f2 * f2 / 4 - f2 / 2) * d1) * h * h / 6 )
          where f2 = f * f; g2 = (1 - f) * (1 - f)
    go total _ _ = (0, total)

------------------------------------------------------------------------
-- From 72.5 km and up

data Gas = Gas
  { molecule :: Double -- ^ weight, where a hydrogen atom is 1
  , thermal :: Double -- ^ thermal diffusion coefficient
  , mixedBelow :: Double -- ^ km; higher up, the stirring is not counted
  , atBase :: Table -- ^ its 'variation' at 120 km; the first number scales the average
  , profile :: Table
    -- ^ [0] average density at 120 km, [1] share of the gas relative to
    -- nitrogen at the ground, [2] height (km) where settling takes over from
    -- stirring, [3] to [7] see 'lowBend' and 'highBend'
  , bends :: [Bend] -- ^ corrections where it is mixed
  , alwaysBends :: [Bend] -- ^ corrections at all heights
  }

-- | A correction for what gravity and stirring do not explain: far below the
-- middle height the density is multiplied by e^goal, far above by 1. The
-- change is spread over two widths (km), often equal. With negative widths
-- it is the other way up.
-- Fields: goal, middle height, the two widths.
data Bend = Bend Goal Double Double Double

data Goal
  = Share Double -- ^ what gives this share, relative to nitrogen, at the ground
  | Fixed Double
  | Sunlit Double -- ^ a number that grows with the average solar flux

-- | Where a bend lies, from a gas's profile and factors for middle and widths.
lowBend, highBend :: Table -> Goal -> Double -> Double -> Double -> Bend
lowBend pdm g m w1 w2 = Bend g (at pdm 4 * m) (at pdm 5 * w1) (at pdm 5 * w2)
highBend pdm g m w1 w2 = Bend g (at pdm 6 * m) (at pdm 7 * w1) (at pdm 7 * w2)

heliumGas, oxygenGas, nitrogen2Gas, oxygen2Gas, argonGas, hydrogenGas, nitrogenGas :: Gas
heliumGas = Gas 4 (-0.38) 200 pdHe pdmHe
  [lowBend pdmHe (Share (at pdmHe 1)) (at pdl2 0) (at pdl2 1) (at pdl2 1)] []
oxygenGas = Gas 16 0 300 pdO pdmO
  [ lowBend pdmO (Sunlit (at pdmO 1 * at pdl2 16)) (at pdl2 2) (at pdl2 3) (at pdl2 4)
  , highBend pdmO (Fixed (at pdmO 3 * at pdl2 14)) (at pdl2 12) (at pdl2 13) (at pdl2 13) ] []
nitrogen2Gas = Gas 28 0 160 pdN2 pdmN2 [] []
oxygen2Gas = Gas 32 0 250 pdO2 pdmO2
  [lowBend pdmO2 (Share (at pdmO2 1)) (at pdl2 6) (at pdl2 7) (at pdl2 7)]
  [highBend pdmO2 (Sunlit (at pdmO2 3 * at pdl2 23)) (at pdl2 21) (at pdl2 22) (at pdl1 22)]
argonGas = Gas 40 0.17 240 pdAr pdmAr
  [lowBend pdmAr (Share (at pdmAr 1)) (at pdl2 8) (at pdl2 9) (at pdl2 9)] []
hydrogenGas = Gas 1 (-0.38) 320 pdH pdmH
  [ lowBend pdmH (Share (at pdmH 1 * abs (at pdl2 17))) (at pdl2 10) (at pdl2 11) (at pdl2 11)
  , highBend pdmH (Fixed (at pdmH 3 * at pdl2 20)) (at pdl2 18) (at pdl2 19) (at pdl2 19) ] []
nitrogenGas = Gas 14 0 450 pdN pdmN
  [ lowBend pdmN (Share (at pdmN 1 * at pdl1 2)) (at pdl1 0) (at pdl1 1) (at pdl1 1)
  , highBend pdmN (Fixed (at pdmN 3 * at pdl1 5)) (at pdl1 3) (at pdl1 4) (at pdl1 4) ] []

-- | Weight of the average molecule of mixed air.
airWeight :: Double
airWeight = at pdmN2 4

-- | The air at a height of 72.5 km or more, and what the air below needs to
-- know about it.
upperAir :: Sky -> Double -> (Air, Foot)
upperAir sky z = (air, Foot (nitrogenBase * settled airWeight 0 here) end72)
  where
    earth = earthAt (lat sky)

    -- Far above, the temperature and the gradient vary, but Orekit (as the
    -- original) leaves that out where it has little effect.
    bates = Bates far low steepness
    steepness = at ptm 3 * at ps 0 * variedIf (z > 72.5) ps / (far - low)
    far = at ptm 0 * at pt 0 * variedIf (z > joint) pt
    low = at ptm 1 * at pdT120 0 * variedIf True pdT120
    variedIf yes k = if yes then 1 + variation sky k else 1

    -- The spline from the joint down to 72.5 km. Its temperatures are plain
    -- averages when asked for the air above 300 km, where it matters little.
    thermosphere = layer earth (End joint tJoint slope)
      [(110, node 6 ptl1), (100, node 2 ptl2), (90, node 7 ptl3)] end72
    end72 = End 72.5 t72
      (at ptm 8 * at pma9 0 * (1 + vary pma9) * (t72 / average 4 ptl4) ^ (2 :: Int))
    (tJoint, levelJoint) = above earth bates joint
    slope = (far - tJoint) * steepness
      * ((radius earth + 120) / (radius earth + joint)) ^ (2 :: Int)
    t72 = node 4 ptl4
    node i k = average i k / (1 - vary k)
    average i k = at ptm i * at k 0
    vary k = if z < 300 then variationBelow sky k else 0

    levelAt y
      | y >= joint = snd (above earth bates y)
      | otherwise = levelJoint `andThen` within earth thermosphere y
    here = levelAt z

    base gas = at (profile gas) 0 * exp (variation sky (atBase gas)) * at (atBase gas) 0

    -- The density at 120 km that mixed air would need, to hold as much of the
    -- gas as settled air does where the two balance. That height is fixed,
    -- except for nitrogen, where it moves a little with the season.
    mixedBase gas n balance = n * settled (molecule gas - airWeight) (thermal gas - 1) (levelAt balance)
    nitrogenBase = mixedBase nitrogen2Gas (base nitrogen2Gas) (at pdmN2 2 * seasonal)
    seasonal = at pdl2 24 * (1 + at pdl1 24 * sin (perDegree * lat sky) * yearly sky pt 13)

    amount gas
      | z > mixedBelow gas = bent (alwaysBends gas) alone
      | otherwise = bent (alwaysBends gas ++ bends gas) (blend (molecule gas) alone mixture)
      where
        n = base gas
        alone = n * settled (molecule gas) (thermal gas) here
        mixture = gasBase * settled airWeight 0 here
        gasBase = if molecule gas == molecule nitrogen2Gas then nitrogenBase
                  else mixedBase gas n (at (profile gas) 2)
        bent bs d = d * exp (sum (map bend bs))
        bend (Bend g m w1 w2) = size / (1 + (exp ((z - m) / w1) + exp ((z - m) / w2)) / 2)
          where
            size = case g of
              Fixed r -> r
              Sunlit r -> r * (1 + at pdl1 23 * sunlight sky)
              Share r -> log (r * nitrogenBase / gasBase)

    air = Air
      { helium = amount heliumGas
      , oxygen = amount oxygenGas
      , nitrogen2 = amount nitrogen2Gas
      , oxygen2 = amount oxygen2Gas
      , argon = amount argonGas
      , hydrogen = amount hydrogenGas
      , nitrogen = amount nitrogenGas
      , hotOxygen = hotOxygenAt sky earth z
      }

-- | Close to the larger of settled and mixed for a gas lighter than air, and
-- to the smaller for a heavier one, with a smooth turn between the two.
-- Arguments: the gas's weight, its settled and its mixed density.
blend :: Double -> Double -> Double -> Double
blend weight alone mixture
  | x < -10 = alone
  | x > 10 = mixture
  | otherwise = alone * (1 + exp x) ** (1 / a)
  where
    a = at pdmN2 3 * at pdl2 5 / (airWeight - weight)
    x = a * log (mixture / alone)

-- | Oxygen atoms much hotter than the rest, which matter above about 500 km.
-- They have one temperature at all heights, and fade away below 550 km; under
-- the joint there are none to speak of, so the curve there does not matter.
hotOxygenAt :: Sky -> Earth -> Double -> Double
hotOxygenAt sky earth z =
  at pdmHotO 0 * exp (variation sky pdHotO) * at pdHotO 0
    * exp (-(16 * pull earth 120 / t * rise earth 120 (max joint z)))
    * exp (-(fade * 16 * pull earth from / t * (exp ((from - z) / fade) - 1)))
  where
    t = at pdmHotO 9 * at pdl1 6
    fade = at pdmHotO 5
    from = at pdmHotO 4

------------------------------------------------------------------------
-- Below 72.5 km

-- | Mixed nitrogen (per cm³) at 72.5 km, and the temperature there.
data Foot = Foot Double End

-- | Mixed air in two more layers. The air just under 72.5 km is still a
-- little different; that fades out at 62.5 km.
lowerAir :: Sky -> Double -> Air
lowerAir sky z = Air
  { helium = share (helium edge) (at pdmHe 1)
  , nitrogen2 = n2
  , oxygen2 = share (oxygen2 edge) (at pdmO2 1)
  , argon = share (argon edge) (at pdmAr 1)
  , oxygen = 0, hydrogen = 0, nitrogen = 0, hotOxygen = 0
  }
  where
    earth = earthAt (lat sky)
    (edge, Foot n2Mixed ceiling72) = upperAir sky 72.5

    mesosphere = layer earth ceiling72 [(55, node 0 pma1), (45, node 1 pma2)] end32
    end32 = End 32.5 t32
      (at pavgm 8 * at pma10 0 * (1 + vary pma10) * (t32 / average 2 pma3) ^ (2 :: Int))
    t32 = node 2 pma3
    stratosphere = layer earth end32
      [(20, node 3 pma4), (15, node 4 pma5), (10, node 5 pma6)]
      (End 0 t0 (at pavgm 7 * at pma8 0 * (1 + vary pma8) * (t0 / average 6 pma7) ^ (2 :: Int)))
    t0 = node 6 pma7
    node i k = average i k / (1 - vary k)
    average i k = at pavgm i * at k 0
    vary = variationBelow sky

    level
      | z > 32.5 = within earth mesosphere z
      | otherwise = within earth mesosphere 32.5 `andThen` within earth stratosphere z

    n2 = n2Mixed * settled airWeight 0 level * fading (nitrogen2 edge / n2Mixed)
    share n ratio = n2 * ratio * fading (n / (nitrogen2 edge * ratio))
    fading excess = 1 + (excess - 1) * max 0 (1 - (72.5 - z) / 10)
