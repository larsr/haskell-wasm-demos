-- | The satellites: what is known about each, where it is, and what it
-- looks like on the screen. In the terms of this program; the numbers come
-- from the libraries (Space.Sgp4 for positions, Time for when).
module Catalogue
  ( Catalogue (..), Satellite (..), satellites
  , Kind (..), kindFromCode, kindName
  , Freshness (..), freshness, freshnessName
  , ColourBy (..), colourByFromCode, Colour, colourOf, colourKey
  , Filter, filterFromMask, isShown
  , computed, positionAt, trajectory, periodOf
  ) where

import GHC.Arr (Array, unsafeAt)
import Geometry.Frame (In (..), turn)
import Geometry.Vector (V3 (..), norm, (*^))
import Space.Frame (EarthFixed, Teme, earthTurn)
import Space.Sgp4 (Elements (..), Satrec, meanMotion, sgp4)
import Time (Duration, Instant, between, inDays, inMinutes, later, minutes)

-- | What is known about the satellites, fixed after loading.
data Catalogue = Catalogue
  { count :: !Int
  , satrecs :: !(Array Int Satrec)
  , elements :: !(Array Int Elements)
  , epochs :: !(Array Int Instant) -- ^ when each satellite's elements are for
  , kinds :: !(Array Int Kind)
  , base :: !Instant -- ^ times on the graphics card count minutes from this
  }

-- | One object of the catalogue (by its place in it).
newtype Satellite = Satellite Int
  deriving (Eq)

satellites :: Catalogue -> [Satellite]
satellites c = map Satellite [0 .. count c - 1]

-- | What sort of object it is, as Space-Track says.
data Kind = Payload | RocketBody | Debris | Unknown | NotGiven
  deriving (Eq, Enum, Bounded)

-- | The code the page gives (see satellites-data.js).
kindFromCode :: Int -> Kind
kindFromCode k = if k >= 0 && k <= 3 then toEnum k else NotGiven

kindName :: Kind -> String
kindName k = case k of
  Payload -> "payload"
  RocketBody -> "rocket body"
  Debris -> "debris"
  Unknown -> "unknown"
  NotGiven -> "not given"

-- | How old a satellite's elements are. Objects that are tracked get new
-- elements at least daily; old ones are lost, or too small or far to see
-- often, and their positions may be far off.
data Freshness = Fresh | Ageing | Lost
  deriving (Eq, Enum, Bounded)

freshness :: Catalogue -> Instant -> Satellite -> Freshness
freshness c t (Satellite i)
  | age < 3 = Fresh
  | age < 30 = Ageing
  | otherwise = Lost
  where age = inDays (between (epochs c `unsafeAt` i) t)

freshnessName :: Freshness -> String
freshnessName f = case f of
  Fresh -> "elements < 3 days old"
  Ageing -> "3 to 30 days old"
  Lost -> "older (not tracked)"

-- | What the colour of a dot says.
data ColourBy = ByOrbit | ByKind | ByFreshness
  deriving (Eq)

colourByFromCode :: Int -> ColourBy
colourByFromCode k = case k of
  1 -> ByKind
  2 -> ByFreshness
  _ -> ByOrbit

type Colour = (Double, Double, Double)

-- | The time of one revolution.
periodOf :: Catalogue -> Satellite -> Duration
periodOf c (Satellite i) = minutes (2 * pi / meanMotion (satrecs c `unsafeAt` i))

-- | The colour of a satellite, and the line of the key it belongs to.
colourOf :: ColourBy -> Catalogue -> Instant -> Satellite -> (Int, Colour)
colourOf by c t s@(Satellite i) = case by of
  ByOrbit -> orbitColour (inMinutes (periodOf c s)) (elEcco (elements c `unsafeAt` i))
  ByKind -> let k = kinds c `unsafeAt` i in (fromEnum k, kindColour k)
  ByFreshness -> let f = freshness c t s in (fromEnum f, freshnessColour f)

-- | The key: the name and colour of each line, in order.
colourKey :: ColourBy -> [(String, Colour)]
colourKey by = case by of
  ByOrbit -> [ (name, colour) | (name, colour) <- orbitKinds ]
  ByKind -> [ (kindName k, kindColour k) | k <- [minBound .. maxBound] ]
  ByFreshness -> [ (freshnessName f, freshnessColour f) | f <- [minBound .. maxBound] ]

-- | By kind of orbit, from the period (minutes) and eccentricity.
orbitColour :: Double -> Double -> (Int, Colour)
orbitColour period ecc
  | ecc > 0.25 = pickKey 3
  | period < 225 = pickKey 0
  | period < 1300 = pickKey 1
  | period < 1600 = pickKey 2
  | otherwise = pickKey 4
  where pickKey k = (k, snd (orbitKinds !! k))

orbitKinds :: [(String, Colour)]
orbitKinds =
  [ ("low orbit (period < 225 min)", (1.0, 0.82, 0.3))
  , ("medium orbit (navigation)", (0.45, 1.0, 0.45))
  , ("geosynchronous (about 1 day)", (1.0, 0.45, 0.85))
  , ("very elliptical", (0.45, 0.85, 1.0))
  , ("other", (0.7, 0.7, 0.7))
  ]

kindColour :: Kind -> Colour
kindColour k = case k of
  Payload -> (1.0, 0.82, 0.3)
  RocketBody -> (1.0, 0.45, 0.85)
  Debris -> (1.0, 0.4, 0.3)
  Unknown -> (0.45, 0.85, 1.0)
  NotGiven -> (0.7, 0.7, 0.7)

freshnessColour :: Freshness -> Colour
freshnessColour f = case f of
  Fresh -> (0.45, 1.0, 0.45)
  Ageing -> (1.0, 0.82, 0.3)
  Lost -> (1.0, 0.35, 0.3)

-- | Which satellites are shown: by kind and by the age of the elements.
data Filter = Filter [Kind] [Freshness]

-- | From the page's bits: one per kind (bits 0 to 4), then one per
-- freshness (bits 5 to 7).
filterFromMask :: Int -> Filter
filterFromMask m =
  Filter [ k | k <- [minBound .. maxBound], bit (fromEnum k) ]
         [ f | f <- [minBound .. maxBound], bit (5 + fromEnum f) ]
  where bit b = (m `div` (2 ^ b)) `mod` 2 == (1 :: Int)

isShown :: Filter -> Catalogue -> Instant -> Satellite -> Bool
isShown (Filter ks fs) c t s@(Satellite i) = (kinds c `unsafeAt` i) `elem` ks && freshness c t s `elem` fs

-- | Where a satellite is at an instant, if SGP4 can say (km).
-- | SGP4 for one satellite at an instant: its position (km) and velocity
-- (km/s) among the stars, or the failure if there is none. A position that
-- is not a number, or more than a million km away, counts as a failure too:
-- long after an orbit has decayed, SGP4 can give positions again that grow
-- without bound (one object, with elements two years old, came out 10^12 km
-- away), and SGP4 does not hold that far from the Earth anyway.
computed :: Catalogue -> Instant -> Satellite -> r -> (Double -> Double -> Double -> Double -> Double -> Double -> r) -> r
computed c t (Satellite i) failure success =
  sgp4 (satrecs c `unsafeAt` i) (inMinutes (between (epochs c `unsafeAt` i) t)) (const failure) checked
  where
    checked x y z vx vy vz
      | r2 < 1e12 = success x y z vx vy vz -- also false when one is NaN
      | otherwise = failure
      where r2 = x * x + y * y + z * z

positionAt :: Catalogue -> Instant -> Satellite -> Maybe (In Teme)
positionAt c t s = computed c t s Nothing (\x y z _ _ _ -> Just (In (V3 x y z)))

-- | The orbit and the ground track over one revolution from an instant. The
-- orbit is among the stars (the graphics turn it with the Earth); each
-- point of the track is where the satellite is overhead at its own time,
-- on a sphere of the given radius.
trajectory :: Catalogue -> Double -> Instant -> Satellite -> ([In Teme], [In EarthFixed])
trajectory c radius t s = unzip
  [ (p, In ((radius / norm v) *^ v))
  | k <- [0 .. steps]
  , let at = later (minutes (inMinutes (periodOf c s) * fromIntegral k / fromIntegral steps)) t
  , Just p <- [positionAt c at s]
  , let In v = turn (earthTurn at) p
  ]
  where steps = 256 :: Int
