-- | The same forces as "Predictions.Force" and "Predictions.Gravity", written with
-- geometric algebra; and the motion as a spinor, which plain vectors
-- cannot express.
module Predictions.GeometricForce
  ( Force, World (..), fromEnv
  , central, harmonics, tide, sunlight, lighting, drag
  , Motion (..), vectorMotion, spinorMotion, step, upTo
  ) where

import Data.Complex
import Predictions.Env (Env)
import qualified Predictions.Env as E
import Predictions.Geometric
import Geometry.Frame (In (..), rotationOf)
import Geometry.Vector (Rot (..), V3 (..))

-- | The surroundings at one moment. The rotor takes inertial to Earth-fixed
-- directions; the Earth turns in the plane 'spin'.
data World = World { time :: !Double, toEarth, spin, sun, moon :: !MV }

fromEnv :: Env -> World
fromEnv e = World (E.time e) (scalar w - plane x y z) (i3 * fromV3 (coordinates (E.spin e))) (fromV3 (coordinates (E.sun e))) (fromV3 (coordinates (E.moon e)))
  where Rot w (V3 x y z) = rotationOf (E.toEarth e)

-- | Acceleration from the surroundings, position and velocity.
type Force = World -> MV -> MV -> MV

central :: Double -> Force
central gm _ r _ = -scalar gm * r / abs r ^ (3 :: Int)

tide :: Double -> (World -> MV) -> Force
tide gm body w r _ = scalar gm * (pull (s - r) - pull s)
  where s = body w; pull d = d / abs d ^ (3 :: Int)

-- | Arguments: density from surroundings and Earth-fixed position; Cd A/m.
drag :: (World -> MV -> Double) -> Double -> Force
drag air k w r v = scalar (-0.5 * air w (turn (toEarth w) r) * k) * abs v' * v'
  where v' = v - r .| spin w -- the air turns with the Earth

-- | Arguments: pressure times distance squared, times Cr A/m; 'lighting'.
sunlight :: Double -> (World -> MV -> Double) -> Force
sunlight k lit w r _ = scalar (k * lit w r) * d / abs d ^ (3 :: Int)
  where d = r - sun w

-- | The visible part of the Sun. Arguments: the Earth's radius and
-- flattening, the Sun's radius.
lighting :: Double -> Double -> Double -> World -> MV -> Double
lighting a f rSun w r
  | apart - earth + disc <= 1e-10 = 0
  | apart - earth - disc >= -1e-10 = 1
  | otherwise = 1 - (segment disc x1 + segment earth x2) / (pi * disc * disc)
  where
    p = turn (toEarth w) r; s = turn (toEarth w) (sun w)
    -- Stretched along the axis, the Earth is a ball, and the horizon is a
    -- turn away from the point below us, in the plane of us and the Sun.
    stretch k v = v + scalar ((k - 1) * real (v * e3)) * e3
    q = stretch (1 / (1 - f)) p
    below = scalar a * signum q
    horizon = stretch (1 - f) (turn (turning (acos (a / size q)) (q /\ stretch (1 / (1 - f)) s)) below)
    apart = angle (-p) (s - p); earth = angle (-p) (horizon - p); disc = asin (rSun / size (s - p))
    x1 = (apart * apart - earth * earth + disc * disc) / (2 * apart)
    x2 = apart - x1
    segment rad x = rad * rad * acos (max (-1) (min 1 (x / rad))) - x * sqrt (max 0 (rad * rad - x * x))
    angle u v = atan2 (size (u /\ v)) (real (u * v))

-- | All gravity terms but the first, at an Earth-fixed position. In the
-- plane of the equator, a scalar plus a part of that plane is a complex
-- number, and each pattern is one such number, Z = V + iW. Multiplying by
-- x + iy steps to the next m. Arguments: GM, R, and for each m the list of
-- C - iS for n = m, m+1, ... (with 0 for n = 0).
harmonics :: Double -> Double -> [[Complex Double]] -> MV -> MV
harmonics gm r0 amounts r = scalar (gm / (r0 * r0)) * total amounts (mirrored : columns)
  where
    V3 x y z = toV3 (scalar r0 / r) -- the position, inverted in the ball of radius R
    rho = x * x + y * y + z * z

    -- The patterns of one m, for n = m, m+1, ...
    columns = zipWith column [0 ..] (scanl (\d k -> (k * x :+ k * y) * d) (sqrt rho :+ 0) [1, 3 ..])
    column m d = go m 0 d
      where go n before now = now `seq` now : go (n + 1) now
              (((2 * n + 1) * z / (n + 1 - m)) .* now - ((n + m) * rho / (n + 1 - m)) .* before)

    -- Order -1 is the mirror image of order 1, scaled so that m = 0 needs no
    -- rule of its own.
    mirrored = 0 : 0 : [ ((-1) / (d + 1) / (d + 2)) .* conjugate c | (d, c) <- zip [0 ..] (columns !! 1) ]

    -- Each force component joins a pattern with its neighbours in m.
    total (ks : rest) (left : same@(here : right : _)) =
      terms (0 :: Double) ks (drop 2 left) (drop 1 here) right + total rest same
    total _ _ = 0
      -- d = n - m; a, b, c are the patterns of degree n + 1 and order m-1, m, m+1
    terms = go 0 0
      where
        go xy up d (k : ks) (a : as) (b : bs) (c : cs) =
          let xy' = xy - k * c + ((d + 2) * (d + 1)) .* conjugate (k * a)
          in xy' `seq` go xy' (up - (d + 1) * realPart (k * b)) (d + 1) ks as bs cs
        go (p :+ q) up _ _ _ _ _ = vector (p / 2) (q / 2) up
    f .* (p :+ q) = (f * p) :+ (f * q)

-- | A way to describe motion: how to make the state, what its rate of
-- change is, and how to read time, position and velocity from it.
data Motion = Motion
  { start :: MV -> MV -> [MV]
  , rate :: [MV] -> [MV]
  , readOff :: [MV] -> (Double, MV, MV)
  }

-- | Position and velocity, with time as the clock.
vectorMotion :: (Double -> World) -> Force -> Motion
vectorMotion world force = Motion
  (\r v -> [0, r, v])
  (\y -> let (t, r, v) = look y in [1, v, force (world t) r v])
  look
  where look y = case y of { [t, r, v] -> (real t, r, v); _ -> (0, 0, 0) }

-- | Position as a spinor U: a rotor with a length, with r = U e1 U~. In
-- place of time the clock is s, with dt = |r| ds. Then a Kepler orbit is
-- an harmonic oscillator, U'' = E/2 U, the same all around however
-- elongated, and the other forces f (all but GM/r²) are a small addition:
--
-- > U'' = E/2 U + |r|/2 f U e1,   E = v²/2 - GM/|r|
spinorMotion :: Double -> (Double -> World) -> Force -> Motion
spinorMotion gm world force = Motion
  (\r v -> let u = scalar (sqrt (size r)) * halfway r in [0, u, 0.5 * v * u * e1])
  (\y -> case y of
      [_, u, u'] -> let (t, r, v) = look y
                        energy = scalar (size2 v / 2 - gm / size r)
                    in [abs r, u', 0.5 * (energy * u + abs r * force (world t) r v * u * e1)]
      _ -> y)
  look
  where
    look y = case y of
      [t, u, u'] -> (real t, vectorPart (u * e1 * rev u), vectorPart (2 * u' * e1 / u))
      _ -> (0, 0, 0)
    -- the rotor taking e1 to the direction of r: halfway between them, times e1
    halfway r = let h = signum r + e1 in if size h > 1e-6 then signum (h * e1) else i3 * e3

-- | One step of the clock, by extrapolated midpoints as in
-- 'Predictions.Motion.extrapolated'.
step :: Int -> Motion -> Double -> [MV] -> [MV]
step rows m h y0 = last (foldl' nextRow [] [1 .. rows])
  where
    nextRow prev j = scanl better (midpoint (2 * j)) (zip [1 ..] prev)
      where better new (k, old) = let q = fromIntegral j / fromIntegral (j - k) in add new (1 / (q * q - 1)) (add new (-1) old)
    midpoint n = go (n - 1) y0 (add y0 d (rate m y0))
      where
        d = h / fromIntegral n
        go :: Int -> [MV] -> [MV] -> [MV]
        go 0 a b = zipWith (\p q -> 0.5 * (p + q)) a (add b d (rate m b))
        go k a b = go (k - 1) b (add a (2 * d) (rate m b))
    add a k b = zipWith (\p q -> p + scalar k * q) a b

-- | Follow the motion to a given time, with the clock step h. The last
-- steps are shortened to arrive exactly. Gives position and velocity.
upTo :: Int -> Motion -> Double -> Double -> (MV, MV) -> (MV, MV)
upTo rows m h end (r0, v0) = go (start m r0 v0)
  where
    go y | abs left < 1e-9 = (r, v)
         | otherwise = go (foldr seq () y' `seq` y')
      where
        (t, r, v) = readOff m y
        left = end - t
        pace = case rate m y of { dt : _ -> real dt; _ -> 1 } -- seconds per unit of the clock
        y' = step rows m (if abs left < h * pace then left / pace else h) y
