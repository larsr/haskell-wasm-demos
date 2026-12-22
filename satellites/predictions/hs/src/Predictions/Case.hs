-- | One prediction to make: a satellite, a cut-off time, and all it needs.
-- Read from a directory written by src/export_check.py.
module Predictions.Case (Case (..), Forces (..), loadCase, allForces, rowState) where

import qualified Data.ByteString.Char8 as B
import qualified Data.Map.Strict as M
import Predictions.Env
import Predictions.Force
import Predictions.Gravity
import Table.Text
import Numerics.Samples (samples)
import Geometry.Vector
import System.Directory (doesFileExist)
import Time (Instant, fromTT, seconds)

data Case = Case
  { title :: String
  , field :: Field
  , epoch :: Instant -- ^ the cut-off
  , env :: Double -> Env -- ^ t counts seconds from the cut-off
  , orekitStart :: State -- ^ what Orekit fitted at the cut-off
  , orekitCd :: Double
  , orekitRms :: Double -- ^ m
  , constant :: String -> Double -- ^ a number from meta.txt
  , measured :: Atmosphere -- ^ density measured on board, or none
  , precise :: [(Double, State)] -- ^ the precise orbit, every 60 s from -24 h
  , forces :: Forces
  }

-- | The forces by name, so that one can be replaced or left out.
data Forces = Forces
  { pointMass, field40, sunPull, moonPull, light :: Force
  , air :: Double -> Force -- ^ given the drag coefficient
  , hasAir :: Bool
  }

allForces :: Forces -> Double -> [(String, Force)]
allForces f cd =
  [ ("central", pointMass f), ("harmonics", field40 f), ("sun", sunPull f)
  , ("moon", moonPull f), ("srp", light f), ("drag", air f cd) ]

loadCase :: FilePath -> FilePath -> IO Case
loadCase dir gravityFile = do
  meta <- M.fromList . concatMap (pair . B.words) . B.lines <$> B.readFile (file "meta.txt")
  let text k = M.findWithDefault (error ("meta.txt: no " ++ k)) (B.pack k) meta
      num = number . text
  grav <- readField (round (num "degree")) gravityFile
  frames <- tableEnv <$> table (file "frames.txt")
  withDensity <- doesFileExist (file "density.txt")
  density <- if withDensity
    then measuredDensity . samples . concatMap split <$> table (file "density.txt")
    else pure (\_ _ -> 0)
  truth <- table (file "truth.txt")
  let start = fromTT (num "epoch_tt_j2000")
      lit = lighting (num "earth_a") (num "earth_f") (num "sun_radius")
  pure Case
    { title = unwords [ B.unpack (text k) | k <- ["sat", "cutoff", "run"] ]
    , field = grav
    , epoch = start
    , env = frames
    , orekitStart = State (V3 (num "x") (num "y") (num "z")) (V3 (num "vx") (num "vy") (num "vz"))
    , orekitCd = num "cd"
    , orekitRms = num "fit_rms"
    , constant = num
    , measured = density
    , precise = [ (t, s) | r@(t : _) <- truth, Just s <- [rowState r], not (isNaN (norm (pos s))) ]
    , forces = Forces
        { pointMass = central (num "mu")
        , field40 = gravity (hourly grav start (seconds (-90000)) (seconds 700000))
        , sunPull = thirdBody (num "gm_sun") sun
        , moonPull = thirdBody (num "gm_moon") moon
        , light = sunlight (num "srp_p_ref") (num "srp_d_ref") lit
                    (Ball (num "srp_area") (num "mass") (num "cr"))
        , air = drag density . Ball (num "area") (num "mass")
        , hasAir = withDensity
        }
    }
  where
    file name = dir ++ "/" ++ name
    pair (k : v : _) = [(k, v)]
    pair _ = []
    split (t : vs) = [(t, vs)]
    split [] = []

-- | A row of t, position, velocity.
rowState :: [Double] -> Maybe State
rowState (_ : x : y : z : vx : vy : vz : _) = Just (State (V3 x y z) (V3 vx vy vz))
rowState _ = Nothing
