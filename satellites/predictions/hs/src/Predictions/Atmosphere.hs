-- | The density models behind one type, so that they can be exchanged.
module Predictions.Atmosphere
  ( Here (..), here, Model, models, onOrbit
  ) where

import qualified Predictions.Density.Dtm as Dtm
import qualified Predictions.Density.Jb2008 as Jb
import qualified Predictions.Density.Msis as Msis
import qualified Predictions.Density.Simple as Simple
import Predictions.Env (Env (..))
import Predictions.Force (Atmosphere)
import Geometry.Ellipsoid
import Predictions.SolarIndices (SolarIndices, indicesAt)
import Geometry.Frame (In (..), turn)
import Geometry.Vector
import Space.Frame (EarthFixed)
import Predictions.Weather
import Time

-- | A moment, a place, and where the Sun is.
data Here = Here
  { when :: !UtcTime
  , at :: !Place
  , position, sunAt :: !(V3 Double) -- ^ Earth-fixed. Only the direction matters for the Sun
  }

here :: Double -> Double -> UtcTime -> In EarthFixed -> In EarthFixed -> Here
here a f m (In r) (In s) = Here m (geodetic a f r) r s

-- | kg/m³
type Model = Here -> Double

models :: Weather -> SolarIndices -> [(String, Model)]
models w s =
  [ ("msis", Msis.density . msis), ("msis3h", Msis.densityWith Msis.ThreeHourly . msis)
  , ("dtm", \h -> Dtm.density (Dtm.input w (when h) (at h) (Dtm.localTime (sunAt h) (position h))))
  , ("jb", \h -> let sun = geodetic 6378136.6 (1 / 298.25642) (149597870700 *^ unit (sunAt h))
                 in Jb.density (Jb.Input (when h) (at h) (longitude sun) (latitude sun) (indicesAt s (when h))))
  , ("simple", \h -> Simple.density Simple.fitted (Simple.input Simple.fitted w (when h) (at h) (unit (sunAt h))))
  ]
  where
    msis h = Msis.Input
      { Msis.dayOfYear = dayOfYear (utcDay (when h)), Msis.secondOfDay = utcSecond (when h)
      , Msis.latitude = latitude (at h), Msis.longitude = longitude (at h), Msis.height = height (at h)
      , Msis.localTime = Msis.apparentTime (sunAt h) (position h)
      , Msis.f107 = fluxYesterday w (when h), Msis.f107a = fluxMean w (when h), Msis.aps = apHistory w (when h) }

-- | As the drag force wants it. Arguments: the Earth's radius and
-- flattening, and the start of the prediction.
onOrbit :: Double -> Double -> Instant -> Model -> Atmosphere
onOrbit a f start model env r =
  model (here a f (toUtc (later (seconds (time env)) start)) r (turn (toEarth env) (sun env)))
