{-# LANGUAGE Strict #-}

-- | Geometric algebra of space: one kind of number for scalars, vectors,
-- planes and rotations, with one product.
--
-- The product of a vector with itself is its length squared, and two
-- perpendicular vectors anticommute. Everything else follows. In three
-- dimensions, I = e1 e2 e3 commutes with everything and I² = -1, so a
-- general element can be stored as a complex number and a complex vector:
--
-- > (a + b I)  +  (v + w I)      a scalar, b volume, v vector, w I a plane
--
-- where the plane w I is the one perpendicular to w.
module Predictions.Geometric
  ( MV, scalar, vector, plane, i3, e1, e2, e3
  , rev, size, size2, even', vectorPart, real, (/\), (.|), turn, turning
  , fromV3, toV3
  ) where

import Data.Complex
import Geometry.Vector (V3 (..))

data MV = MV (Complex Double) (Complex Double) (Complex Double) (Complex Double)
  deriving (Eq, Show)

-- | The geometric product is *, so ordinary algebra can be written as is.
instance Num MV where
  MV s x y z + MV s' x' y' z' = MV (s + s') (x + x') (y + y') (z + z')
  MV s x y z * MV s' x' y' z' = MV
    (s * s' + x * x' + y * y' + z * z')
    (s * x' + x * s' + i (y * z' - z * y'))
    (s * y' + y * s' + i (z * x' - x * z'))
    (s * z' + z * s' + i (x * y' - y * x'))
    where i (a :+ b) = (-b) :+ a
  negate (MV s x y z) = MV (-s) (-x) (-y) (-z)
  fromInteger = scalar . fromInteger
  abs = scalar . size
  signum a = a / abs a

-- | Vectors and rotations can be divided by: the inverse of a is its
-- reverse over its length squared.
instance Fractional MV where
  recip a = rev a * scalar (1 / size2 a)
  fromRational = scalar . fromRational

scalar :: Double -> MV
scalar a = MV (a :+ 0) 0 0 0

vector, plane :: Double -> Double -> Double -> MV
vector x y z = MV 0 (x :+ 0) (y :+ 0) (z :+ 0)
plane x y z = i3 * vector x y z -- the plane perpendicular to this vector

i3, e1, e2, e3 :: MV
i3 = MV (0 :+ 1) 0 0 0
e1 = vector 1 0 0
e2 = vector 0 1 0
e3 = vector 0 0 1

-- | Reverse the order of all products: turns a rotation around.
rev :: MV -> MV
rev (MV s x y z) = MV (conjugate s) (conjugate x) (conjugate y) (conjugate z)

size2, size, real :: MV -> Double
size2 (MV s x y z) = sum' [ realPart (c * conjugate c) | c <- [s, x, y, z] ] where sum' = foldr (+) 0
size = sqrt . size2
real (MV (a :+ _) _ _ _) = a

-- | The part made of scalars and planes; the part made of vectors.
even', vectorPart :: MV -> MV
even' (MV (a :+ _) (_ :+ x) (_ :+ y) (_ :+ z)) = MV (a :+ 0) (0 :+ x) (0 :+ y) (0 :+ z)
vectorPart (MV _ (x :+ _) (y :+ _) (z :+ _)) = vector x y z

infixl 8 /\, .|

-- | The plane that two vectors span.
(/\) :: MV -> MV -> MV
a /\ b = 0.5 * (a * b - b * a)

-- | A vector's part in a plane, turned a quarter turn in it.
(.|) :: MV -> MV -> MV
v .| b = 0.5 * (v * b - b * v)

-- | Turn anything with a rotor.
turn :: MV -> MV -> MV
turn r a = r * a * rev r

-- | The rotor that turns by an angle in a plane, in the direction from the
-- first vector to the second in a /\ b.
turning :: Double -> MV -> MV
turning angle b = scalar (cos (angle / 2)) - scalar (sin (angle / 2)) * b / abs b

fromV3 :: V3 Double -> MV
fromV3 (V3 x y z) = vector x y z

toV3 :: MV -> V3 Double
toV3 (MV _ (x :+ _) (y :+ _) (z :+ _)) = V3 x y z
