-- | Checks our SGP4 against Orekit's, from the same two-line elements.
--
-- Usage: check-sgp4 FILE     (sgp4.txt from src/export_check.py)
module Main (main) where

import Space.Sgp4
import Space.Tle
import System.Environment (getArgs)
import Text.Printf (printf)

main :: IO ()
main = do
  args <- getArgs
  text <- readFile (concat args)
  case lines text of
    l1 : l2 : rest -> do
      let sat = sgp4init Improved (fromTle l1 l2)
          -- the rows count from the cut-off, SGP4 from the elements' epoch
          offset = case [ read v | ["#", "tle_epoch_from_cutoff", v] <- map words rest ] of
            v : _ -> v
            [] -> 0 :: Double
          rows = [ map read ws | l <- rest, take 1 l /= "#", let ws = words l, length ws == 7 ] :: [[Double]]
          diffs = [ sgp4 sat ((t - offset) / 60) (const (1 / 0)) (\x y z _ _ _ ->
                      sqrt (sum [ (a - b) ^ (2 :: Int) | (a, b) <- zip [x, y, z] ref ]))
                  | t : ref <- rows ]
      printf "SGP4: %d positions over 7 days, largest difference to Orekit %.2e m\n"
        (length diffs) (1000 * maximum diffs)
    _ -> error "expected two lines of elements"
