{-# LANGUAGE Strict #-}

-- | Vectors in space, and rotations between frames.
module Orbit.Vec
  ( V3 (..), zero, (^+^), (^-^), (*^), neg, dot, cross, norm, unit, angle
  , vsum
  , Rot (..), fromRows, rotate, inverse, slerp
  ) where

data V3 = V3 Double Double Double
  deriving (Eq, Show)

infixl 6 ^+^, ^-^
infixr 7 *^

zero :: V3
zero = V3 0 0 0

(^+^), (^-^) :: V3 -> V3 -> V3
V3 a b c ^+^ V3 x y z = V3 (a + x) (b + y) (c + z)
V3 a b c ^-^ V3 x y z = V3 (a - x) (b - y) (c - z)

(*^) :: Double -> V3 -> V3
k *^ V3 x y z = V3 (k * x) (k * y) (k * z)

neg :: V3 -> V3
neg = ((-1) *^)

dot :: V3 -> V3 -> Double
dot (V3 a b c) (V3 x y z) = a * x + b * y + c * z

cross :: V3 -> V3 -> V3
cross (V3 a b c) (V3 x y z) = V3 (b * z - c * y) (c * x - a * z) (a * y - b * x)

norm :: V3 -> Double
norm v = sqrt (dot v v)

unit :: V3 -> V3
unit v = (1 / norm v) *^ v

-- | Angle between two vectors; accurate also when they are nearly parallel.
angle :: V3 -> V3 -> Double
angle a b = atan2 (norm (cross a b)) (dot a b)

vsum :: [V3] -> V3
vsum = foldr (^+^) zero

-- | A rotation, as a unit quaternion: a scalar and a vector part.
data Rot = Rot Double V3

-- | From a rotation matrix given by its rows, so that
-- @rotate (fromRows a b c) v == V3 (dot a v) (dot b v) (dot c v)@.
fromRows :: V3 -> V3 -> V3 -> Rot
fromRows (V3 m00 m01 m02) (V3 m10 m11 m12) (V3 m20 m21 m22)
  -- Shepperd's method: divide by the largest component.
  | t >= m00 && t >= m11 && t >= m22 = let w = sqrt (1 + t) / 2; k = 1 / (4 * w)
      in Rot w (V3 (k * (m21 - m12)) (k * (m02 - m20)) (k * (m10 - m01)))
  | m00 >= m11 && m00 >= m22 = let x = sqrt (1 + m00 - m11 - m22) / 2; k = 1 / (4 * x)
      in Rot (k * (m21 - m12)) (V3 x (k * (m01 + m10)) (k * (m02 + m20)))
  | m11 >= m22 = let y = sqrt (1 + m11 - m00 - m22) / 2; k = 1 / (4 * y)
      in Rot (k * (m02 - m20)) (V3 (k * (m01 + m10)) y (k * (m12 + m21)))
  | otherwise = let z = sqrt (1 + m22 - m00 - m11) / 2; k = 1 / (4 * z)
      in Rot (k * (m10 - m01)) (V3 (k * (m02 + m20)) (k * (m12 + m21)) z)
  where t = m00 + m11 + m22

rotate :: Rot -> V3 -> V3
rotate (Rot w u) v = v ^+^ 2 *^ cross u (cross u v ^+^ w *^ v)

inverse :: Rot -> Rot
inverse (Rot w u) = Rot w (neg u)

-- | Turn from one rotation to another at a constant rate; s from 0 to 1.
-- Exact for a frame that turns steadily, as the Earth nearly does.
slerp :: Rot -> Rot -> Double -> Rot
slerp (Rot w0 u0) (Rot w1 u1) s
  | theta < 1e-9 = blend (1 - s) (sign * s)
  | otherwise = blend (sin ((1 - s) * theta) / sin theta) (sign * sin (s * theta) / sin theta)
  where
    c = w0 * w1 + dot u0 u1
    sign = if c < 0 then -1 else 1 -- q and -q are the same rotation
    theta = atan2 (sqrt (max 0 (1 - c * c))) (abs c)
    blend a b = Rot (a * w0 + b * w1) (a *^ u0 ^+^ b *^ u1)
