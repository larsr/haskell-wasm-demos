{-# LANGUAGE Strict #-}

-- | What pushes a satellite. Each force is an acceleration (m/s²) as a
-- function of the moment and the satellite's state; the total is their
-- sum. A new or better model is another function of the same type.
module Predictions.Force
  ( State (..), Force, total
  , central, gravity, thirdBody
  , Ball (..), sunlight, lighting
  , Atmosphere, drag, measuredDensity
  ) where

import Predictions.Env
import Predictions.Gravity (Coeffs, harmonics)
import Numerics.Samples (Samples, linear)
import Geometry.Frame (In (..), turn, turnBack)
import Geometry.Vector
import Numerics.Integrate (State (..))
import Space.Frame (EarthFixed, Gcrf)

-- A satellite's 'State' is its position (m) and velocity (m/s) in GCRF.

type Force = Env -> State -> V3 Double

total :: [Force] -> Force
total fs env st = vsum [ f env st | f <- fs ]

-- | A point mass at the centre: a = -GM r / |r|³.
central :: Double -> Force
central mu _ (State r _) = (-mu / norm r ^ (3 :: Int)) *^ r

-- | The rest of the gravity field, which turns with the Earth. The
-- coefficients are a function of time, as they change slowly.
gravity :: (Double -> Coeffs) -> Force
gravity coeffs env (State r _) =
  coordinates (turnBack (toEarth env) (In (harmonics (coeffs (time env)) (coordinates (turn (toEarth env) (In r))))))

-- | The Sun or the Moon pulls on the satellite, but also on the Earth, and
-- our origin follows the Earth. Only the difference (the tide) is felt:
-- a = GM ((s - r)/|s - r|³ - s/|s|³).
thirdBody :: Double -> (Env -> In Gcrf) -> Force
thirdBody mu body env (State r _) =
  (mu / norm d ^ (3 :: Int)) *^ d ^-^ (mu / norm s ^ (3 :: Int)) *^ s
  where s = coordinates (body env); d = s ^-^ r

-- | A sphere exposed to light or air: area (m²), mass (kg), and how
-- strongly it reacts (Cr for light, Cd for air).
data Ball = Ball { area, mass, coefficient :: Double }

-- | Sunlight pushes away from the Sun: a = P (d0/d)² Cr A/m, reduced by the
-- part of the Sun's disc the Earth hides.
-- Arguments: pressure P (N/m²) at distance d0 (m), and the 'lighting'.
sunlight :: Double -> Double -> (Env -> V3 Double -> Double) -> Ball -> Force
sunlight p d0 lit ball env (State r _) =
  (lit env r * p * (d0 / norm d) ^ (2 :: Int) * coefficient ball * area ball / mass ball / norm d) *^ d
  where d = r ^-^ coordinates (sun env)

-- | The fraction of the Sun's disc that is visible, from 0 (umbra) to 1.
-- The Earth is an ellipsoid (equatorial radius a, flattening f); the Sun
-- is a disc. In the penumbra, the hidden part is where two discs overlap.
-- Arguments: Earth's a and f, the Sun's radius.
lighting :: Double -> Double -> Double -> Env -> V3 Double -> Double
lighting a f rSun env r
  | apart - earth + disc <= 1e-10 = 0
  | apart - earth - disc >= -1e-10 = 1
  | otherwise = 1 - (segment disc x1 + segment earth x2) / (pi * disc * disc)
  where
    p = coordinates (turn (toEarth env) (In r))
    s = coordinates (turn (toEarth env) (sun env))
    toSun = s ^-^ p
    apart = angle (neg p) toSun -- between the Earth's centre and the Sun
    earth = angle (limb ^-^ p) (neg p) -- angular radius of the Earth towards the Sun
    disc = asin (rSun / norm toSun) -- angular radius of the Sun
    -- two overlapping discs, seen flat: the chord lies x1 from the Sun's
    -- centre and x2 from the Earth's
    x1 = (apart * apart - earth * earth + disc * disc) / (2 * apart)
    x2 = (apart * apart + earth * earth - disc * disc) / (2 * apart)
    segment rad x = rad * rad * acos (clamp (x / rad)) - x * sqrt (max 0 (rad * rad - x * x))
    clamp = max (-1) . min 1

    -- The point of the horizon nearest the Sun: cut the ellipsoid with the
    -- plane through its centre, the satellite and the Sun. The cut is an
    -- ellipse with half-axes a along u (in the equator's plane) and b' along v.
    n = unit (cross p s)
    u = unit (V3 (negate (vy n)) (vx n) 0)
    v = cross n u
    b = a * (1 - f)
    b' = 1 / sqrt ((1 - vz v * vz v) / (a * a) + vz v * vz v / (b * b))
    -- scaled so that the ellipse is the unit circle; its tangent points from q
    qx = dot p u / a; qy = dot p v / b'
    d2 = qx * qx + qy * qy
    h = sqrt (d2 - 1)
    tangent sgn = (a * (qx - sgn * h * qy) / d2) *^ u ^+^ (b' * (qy + sgn * h * qx) / d2) *^ v
    limb = let t1 = tangent 1; t2 = tangent (-1)
           in if norm (t1 ^-^ s) <= norm (t2 ^-^ s) then t1 else t2
    vx (V3 k _ _) = k; vy (V3 _ k _) = k; vz (V3 _ _ k) = k

-- | Air density (kg/m³) at a moment and a position (m).
type Atmosphere = Env -> In EarthFixed -> Double

-- | Air resistance: a = -½ ρ Cd A/m |v'| v', where v' is the velocity
-- through the air, and the air turns with the Earth.
drag :: Atmosphere -> Ball -> Force
drag air ball env (State r v) =
  (-0.5 * rho * coefficient ball * area ball / mass ball * norm v') *^ v'
  where
    v' = v ^-^ cross (coordinates (spin env)) r
    rho = air env (turn (toEarth env) (In r))

-- | Density measured on board: right only along this satellite's own path.
measuredDensity :: Samples -> Atmosphere
measuredDensity s env _ = linear s 0 (time env)
