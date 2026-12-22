-- | Predicts satellites' positions a week ahead with every density model,
-- and compares with where they really were.
--
-- Usage: evaluate DATA GRAVITY-FILE OUTDIR CASE...
--   DATA holds the actual weather: SW-observed.txt, SOLFSMY.TXT, DTCFILE.TXT.
--   CASE is a directory DAY/SATELLITE from src/export_cases.py.
--
-- The environment variable METHODS, if set, names the methods to use
-- (such as "simple_act simple_fc"). For each case it writes OUTDIR/DAY-SATELLITE.txt: for every method the
-- fitted drag coefficient and how well the fit was (lines "fit METHOD Cd rms"),
-- and then the error every 20 minutes, in metres
-- (lines "METHOD hours radial along-track cross-track").
module Main (main) where

import Control.Monad (forM_, unless)
import Data.List (isPrefixOf)
import Data.Maybe (isJust)
import Predictions.Atmosphere
import Predictions.Case
import Predictions.Compare (rtn)
import Numerics.Fit
import Predictions.Force
import Predictions.Motion
import Predictions.SolarIndices (readSolarIndices)
import Geometry.Vector
import Predictions.Weather (readWeather)
import System.Directory (doesFileExist, renameFile)
import System.Environment (getArgs, lookupEnv)
import System.IO (IOMode (..), withFile)
import Text.Printf (hPrintf, printf)

main :: IO ()
main = do
  args <- getArgs
  chosen <- maybe (const True) (flip elem . words) <$> lookupEnv "METHODS"
  case args of
    dat : gfc : out : cases -> do
      actual <- modelsFrom (dat ++ "/SW-observed.txt") dat
      forM_ cases $ \dir -> do
        let name = map (\c -> if c == '/' then '-' else c) (lastTwo dir)
            result = out ++ "/" ++ name ++ ".txt"
        done <- doesFileExist result
        unless done $ do
          c <- loadCase dir gfc
          forecast <- do
            there <- doesFileExist (dir ++ "/../weather.txt")
            if there then modelsFrom (dir ++ "/../weather.txt") (dir ++ "/..") else pure []
          withFile (result ++ ".part") WriteMode $ \h ->
            forM_ (evaluate chosen c actual forecast) $ \(method, cd, rms, errors) -> do
              hPrintf h "fit %s %.5f %.3f\n" method cd rms
              forM_ errors $ \(t, V3 r a x) -> hPrintf h "%s %.3f %.1f %.1f %.1f\n" method (t / 3600) r a x
          renameFile (result ++ ".part") result
          printf "%s\n" name
    _ -> putStrLn "usage: evaluate DATA GRAVITY-FILE OUTDIR CASE..."
  where
    modelsFrom sw dir = models <$> readWeather sw <*> readSolarIndices (dir ++ "/SOLFSMY.TXT") (dir ++ "/DTCFILE.TXT")
    lastTwo d = reverse (let (a, b) = break (== '/') (reverse d) in a ++ "/" ++ takeWhile (/= '/') (drop 1 b))

-- | For each method: its name, drag coefficient, how well it fitted (m), and
-- the errors as (seconds after the cut-off, (radial, along, cross)).
evaluate :: (String -> Bool) -> Case -> [(String, Model)] -> [(String, Model)] -> [(String, Double, Double, [(Double, V3 Double)])]
evaluate chosen c actual forecast =
  [ (name, cd, rms, errors) | (name, air') <- methods, chosen name, let (cd, rms, errors) = run air' ]
  where
    onThis = onOrbit (constant c "earth_a") (constant c "earth_f") (epoch c)
    methods =
      [ (n ++ "_act", Just (onThis m)) | (n, m) <- actual ]
      ++ [ (n ++ "_fc", Just (onThis m)) | (n, m) <- forecast, n /= "msis3h" ] -- a forecast has no 3-hour values
      ++ [ ("measured", Just (measured c)) | hasAir (forces c) ]
      ++ [ ("nodrag", Nothing) ]

    -- At 1,350 km one day is too short to see the drag (see src/oe.py).
    fitsCd = not ("Sentinel-6A" `isPrefixOf` title c)
    ball = Ball (constant c "area") (constant c "mass")

    run air' = (cd, rms, errors)
      where
        free = fitsCd && isJust air'
        force p = total (map snd (allForces ((forces c) { air = maybe (\_ _ _ -> V3 0 0 0) (\m -> drag m . ball) air' }) (cdOf p)))
        back p = every 3 (map snd (propagate step (-100) (env c) (force p) (stateOf p)))
        residuals p = concat [ map (/ 0.05) (parts (pos s ^-^ pos m)) ++ map (/ 1e-4) (parts (vel s ^-^ vel m))
                             | (s, Just m) <- zip (back p) day ]
        -- the slope for Cd depends on the density, the others hardly do
        slopes = common ++ [ slopesAt residuals begin 6 0.1 | free ]
        best = lastOf (withSlopes slopes ([0.01, 0.01, 0.01, 1e-5, 1e-5, 1e-5] ++ [ 1e-4 | free ]) residuals begin)
        cd = cdOf best
        rms = sqrt (sum sq / fromIntegral (length sq)) :: Double
          where sq = [ norm (pos s ^-^ pos m) ^ (2 :: Int) | (s, Just m) <- zip (back best) day ]
        errors = [ (t, rtn m s) | (t, s) <- every 10 (takeWhile ((<= 7 * 86400) . fst) (propagate step 120 (env c) (force best) (stateOf best)))
                                , Just m <- [lookup t (precise c)] ]
    step = extrapolated 4

    day = [ lookup (-300 * fromIntegral k) (precise c) | k <- [0 .. 288 :: Int] ]
    begin = parts (pos (orekitStart c)) ++ parts (vel (orekitStart c)) ++ [orekitCd c]
    stateOf p = case p of
      x : y : z : vx : vy : vz : _ -> State (V3 x y z) (V3 vx vy vz)
      _ -> error "six numbers make a state"
    cdOf p = case drop 6 p of { k : _ -> k; [] -> 0 }
    parts (V3 x y z) = [x, y, z]

    -- How the path over the past day answers to each part of the start.
    common = [ slopesAt plain begin i h | (i, h) <- zip [0 ..] [1, 1, 1, 1e-3, 1e-3, 1e-3] ]
    plain p = concat [ map (/ 0.05) (parts (pos s)) ++ map (/ 1e-4) (parts (vel s))
                     | (s, Just _) <- zip (every 3 (map snd (propagate step (-100) (env c) (total (map snd (take 5 (allForces (forces c) 0)))) (stateOf p)))) day ]

every :: Int -> [a] -> [a]
every n xs = case xs of
  x : _ -> x : every n (drop n xs)
  [] -> []

lastOf :: [a] -> a
lastOf = foldr1 (\_ y -> y)
