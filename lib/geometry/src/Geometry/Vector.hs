{-# LANGUAGE Strict #-}

-- | Vectors in space, and rotations between frames, for any kind of number
-- (Double, Float, exact or more precise numbers, numbers that carry their
-- derivatives). Every function is INLINABLE, so that GHC makes a copy for
-- the type it is used with, and the class costs nothing at run time.
module Geometry.Vector
  ( V3 (..), zero, (^+^), (^-^), (*^), neg, dot, cross, norm, unit, angle
  , vsum
  , Rot (..), fromRows, rotate, inverse, slerp
  ) where

data V3 a = V3 a a a
  deriving (Eq, Show)

infixl 6 ^+^, ^-^
infixr 7 *^

{-# INLINABLE zero #-}
zero :: Num a => V3 a
zero = V3 0 0 0

{-# INLINABLE (^+^) #-}
{-# INLINABLE (^-^) #-}
(^+^), (^-^) :: Num a => V3 a -> V3 a -> V3 a
V3 a b c ^+^ V3 x y z = V3 (a + x) (b + y) (c + z)
V3 a b c ^-^ V3 x y z = V3 (a - x) (b - y) (c - z)

{-# INLINABLE (*^) #-}
(*^) :: Num a => a -> V3 a -> V3 a
k *^ V3 x y z = V3 (k * x) (k * y) (k * z)

{-# INLINABLE neg #-}
neg :: Num a => V3 a -> V3 a
neg = ((-1) *^)

{-# INLINABLE dot #-}
dot :: Num a => V3 a -> V3 a -> a
dot (V3 a b c) (V3 x y z) = a * x + b * y + c * z

{-# INLINABLE cross #-}
cross :: Num a => V3 a -> V3 a -> V3 a
cross (V3 a b c) (V3 x y z) = V3 (b * z - c * y) (c * x - a * z) (a * y - b * x)

{-# INLINABLE norm #-}
norm :: Floating a => V3 a -> a
norm v = sqrt (dot v v)

{-# INLINABLE unit #-}
unit :: Floating a => V3 a -> V3 a
unit v = (1 / norm v) *^ v

-- | Angle between two vectors; accurate also when they are nearly parallel.
{-# INLINABLE angle #-}
angle :: RealFloat a => V3 a -> V3 a -> a
angle a b = atan2 (norm (cross a b)) (dot a b)

{-# INLINABLE vsum #-}
vsum :: Num a => [V3 a] -> V3 a
vsum = foldr (^+^) zero

-- | A rotation, as a unit quaternion: a scalar and a vector part.
data Rot a = Rot a (V3 a)

-- | From a rotation matrix given by its rows, so that
-- @rotate (fromRows a b c) v == V3 (dot a v) (dot b v) (dot c v)@.
{-# INLINABLE fromRows #-}
fromRows :: (Ord a, Floating a) => V3 a -> V3 a -> V3 a -> Rot a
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

{-# INLINABLE rotate #-}
rotate :: Num a => Rot a -> V3 a -> V3 a
rotate (Rot w u) v = v ^+^ 2 *^ cross u (cross u v ^+^ w *^ v)

{-# INLINABLE inverse #-}
inverse :: Num a => Rot a -> Rot a
inverse (Rot w u) = Rot w (neg u)

-- | Turn from one rotation to another at a constant rate; s from 0 to 1.
-- Exact for a frame that turns steadily.
{-# INLINABLE slerp #-}
slerp :: RealFloat a => Rot a -> Rot a -> a -> Rot a
slerp (Rot w0 u0) (Rot w1 u1) s
  | theta < 1e-9 = blend (1 - s) (sign * s)
  | otherwise = blend (sin ((1 - s) * theta) / sin theta) (sign * sin (s * theta) / sin theta)
  where
    c = w0 * w1 + dot u0 u1
    sign = if c < 0 then -1 else 1 -- q and -q are the same rotation
    theta = atan2 (sqrt (max 0 (1 - c * c))) (abs c)
    blend a b = Rot (a * w0 + b * w1) (a *^ u0 ^+^ b *^ u1)
