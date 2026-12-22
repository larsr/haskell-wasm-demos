-- | Amounts with a unit: angles and lengths. Each is its own type, so an
-- angle cannot be used as a length, or a number of degrees as radians; the
-- unit is named only where a number goes in or comes out. (Durations are in
-- "Time".)
module Quantity
  ( Angle, radians, degrees, inRadians, inDegrees
  , Length, metres, kilometres, inMetres, inKilometres
  ) where

-- | Radians inside.
newtype Angle = Angle Double
  deriving (Eq, Ord, Show)

radians, degrees :: Double -> Angle
radians = Angle
degrees d = Angle (d * pi / 180)

inRadians, inDegrees :: Angle -> Double
inRadians (Angle a) = a
inDegrees (Angle a) = a * 180 / pi

-- | Metres inside.
newtype Length = Length Double
  deriving (Eq, Ord, Show)

metres, kilometres :: Double -> Length
metres = Length
kilometres k = Length (k * 1000)

inMetres, inKilometres :: Length -> Double
inMetres (Length m) = m
inKilometres (Length m) = m / 1000
