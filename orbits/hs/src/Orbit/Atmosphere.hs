-- | The density models behind one type, so that they can be exchanged.
module Orbit.Atmosphere
  ( Here (..), here, Model, models, onOrbit
  ) where

import qualified Orbit.Density.Dtm as Dtm
import qualified Orbit.Density.Jb2008 as Jb
import qualified Orbit.Density.Msis as Msis
import qualified Orbit.Density.Simple as Simple
import Orbit.Env (Env (..))
import Orbit.Force (Atmosphere)
import Orbit.Place
import Orbit.SolarIndices (SolarIndices, indicesAt)
import Orbit.Vec
import Orbit.Weather

-- | A moment, a place, and where the Sun is.
data Here = Here
  { when :: !Moment
  , at :: !Place
  , position, sunAt :: !V3 -- ^ Earth-fixed. Only the direction matters for the Sun
  }

here :: Double -> Double -> Moment -> V3 -> V3 -> Here
here a f m r = Here m (geodetic a f r) r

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
      { Msis.dayOfYear = dayOfYear (when h), Msis.secondOfDay = second (when h)
      , Msis.latitude = latitude (at h), Msis.longitude = longitude (at h), Msis.height = height (at h)
      , Msis.localTime = Msis.apparentTime (sunAt h) (position h)
      , Msis.f107 = fluxYesterday w (when h), Msis.f107a = fluxMean w (when h), Msis.aps = apHistory w (when h) }

-- | As the drag force wants it. Arguments: the Earth's radius and
-- flattening, and the start of the prediction in TT seconds since J2000.
onOrbit :: Double -> Double -> Double -> Model -> Atmosphere
onOrbit a f start model env r =
  model (here a f (momentTT (start + time env)) r (rotate (toEarth env) (sun env)))
