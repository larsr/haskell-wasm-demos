-- | Vectors that know which frame of reference they are given in, so that
-- coordinates in one frame cannot be used as if they were in another. A
-- frame is named by a type with no values (@data Sky@, @data Ground@); only
-- a 'Turn' between two frames carries a vector from one to the other.
module Geometry.Frame
  ( In (..), Turn
  , turn, turnBack, aboutZ, then', fromRotation, rotationOf
  , turnMatrix
  ) where

import Geometry.Matrix (M4)
import Geometry.Vector

-- | A vector given in frame f.
newtype In f = In { coordinates :: V3 Double }

-- | How the axes of frame b lie in frame a: a rotation that takes the
-- coordinates of a vector in a to its coordinates in b.
newtype Turn a b = Turn (Rot Double)

-- | The turn that the rotation does to coordinates.
fromRotation :: Rot Double -> Turn a b
fromRotation = Turn

rotationOf :: Turn a b -> Rot Double
rotationOf (Turn r) = r

turn :: Turn a b -> In a -> In b
turn (Turn r) (In v) = In (rotate r v)

turnBack :: Turn a b -> In b -> In a
turnBack (Turn r) (In v) = In (rotate (inverse r) v)

-- | Frame b is frame a turned by an angle (radians, anticlockwise seen from
-- +z) about the z axis, so coordinates turn the other way.
aboutZ :: Double -> Turn a b
aboutZ angle' = Turn (Rot (cos (angle' / 2)) (V3 0 0 (-sin (angle' / 2))))

-- | One turn after the other.
then' :: Turn a b -> Turn b c -> Turn a c
then' (Turn (Rot w1 u1)) (Turn (Rot w2 u2)) = Turn (Rot (w2 * w1 - dot u2 u1) (w2 *^ u1 ^+^ w1 *^ u2 ^+^ cross u2 u1))

-- | The turn as a 4 by 4 matrix (column-major), for graphics.
turnMatrix :: Turn a b -> M4
turnMatrix (Turn r) = [x1, y1, z1, 0, x2, y2, z2, 0, x3, y3, z3, 0, 0, 0, 0, 1]
  where
    V3 x1 y1 z1 = rotate r (V3 1 0 0)
    V3 x2 y2 z2 = rotate r (V3 0 1 0)
    V3 x3 y3 z3 = rotate r (V3 0 0 1)
