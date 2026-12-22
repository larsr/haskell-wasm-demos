-- | 4 by 4 matrices for drawing in 3D: a camera, a perspective, and points
-- on the screen. Column-major, as WebGL and OpenGL expect.
module Geometry.Matrix
  ( M4, mul, identity, lookAt, perspective, orthographic, project
  ) where

import Geometry.Vector

-- | Plain lists of 16 numbers: there are a few per frame, so speed does not
-- matter.
type M4 = [Double]

mul :: M4 -> M4 -> M4
mul a b = [sum [a !! (k * 4 + r) * b !! (c * 4 + k) | k <- [0 .. 3]] | c <- [0 .. 3], r <- [0 .. 3]]

identity :: M4
identity = [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]

-- | A camera at eye, looking at centre, with up pointing upwards.
lookAt :: V3 Double -> V3 Double -> V3 Double -> M4
lookAt eye centre up =
  [sx, ux, -fx, 0, sy, uy, -fy, 0, sz, uz, -fz, 0, -dot s eye, -dot u eye, dot f eye, 1]
  where
    f@(V3 fx fy fz) = unit (centre ^-^ eye)
    s@(V3 sx sy sz) = unit (cross f up)
    u@(V3 ux uy uz) = cross s f

-- | Perspective: vertical field of view (radians), width over height, and
-- the nearest and farthest distances shown.
perspective :: Double -> Double -> Double -> Double -> M4
perspective fovy aspect near far =
  [t / aspect, 0, 0, 0, 0, t, 0, 0, 0, 0, (far + near) / (near - far), -1, 0, 0, 2 * far * near / (near - far), 0]
  where
    t = 1 / tan (fovy / 2)

-- | Straight on, without perspective: x from left to right and y from
-- bottom to top fill the screen; z is kept.
orthographic :: Double -> Double -> Double -> Double -> M4
orthographic left right bottom top =
  [2 / (right - left), 0, 0, 0, 0, 2 / (top - bottom), 0, 0, 0, 0, 1, 0
  , -(right + left) / (right - left), -(top + bottom) / (top - bottom), 0, 1]

-- | Where a point ends up on the screen: x and y from -1 to 1, and w (the
-- point is behind the camera when it is not positive).
project :: M4 -> V3 Double -> (Double, Double, Double)
project m (V3 x y z) = (cx / w, cy / w, w)
  where
    row r = m !! r * x + m !! (4 + r) * y + m !! (8 + r) * z + m !! (12 + r)
    cx = row 0
    cy = row 1
    w = row 3
