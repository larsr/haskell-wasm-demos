-- | Checks Space.Sgp4 (lib/space) against Vallado's published test cases: the two-line
-- elements in SGP4-VER.TLE and the expected positions and velocities in
-- tcppver.out (both as distributed with python-sgp4, MIT licence).
--
-- Usage: Verify SGP4-VER.TLE tcppver.out
module Main (main) where

import Data.Char (isSpace)
import qualified Data.Map.Strict as Map
import Space.Sgp4
import System.Environment (getArgs)
import Text.Printf (printf)

data Case = Case Int Elements

-- | Reads a number the way the reference does, allowing ".5", "-.5", "+1".
number :: String -> Double
number s0 = case trim s0 of
  '+' : rest -> number rest
  '-' : rest -> negate (number rest)
  s@('.' : _) -> read ('0' : s)
  s -> read s

trim :: String -> String
trim = reverse . dropWhile isSpace . reverse . dropWhile isSpace

-- | Characters from position a up to (not including) b, counting from 0.
cut :: Int -> Int -> String -> String
cut a b = take (b - a) . drop a

-- | "12345-4" means 0.12345e-4; a leading sign may come first.
impliedDecimal :: String -> Double
impliedDecimal field = sign * number ('.' : mantissa) * 10 ** number expo
  where
    (sign, rest) = case field of
      '-' : r -> (-1, r)
      '+' : r -> (1, r)
      ' ' : r -> (1, r)
      r -> (1, r)
    (mantissa, expo) = splitAt (length rest - 2) rest

parseTle :: String -> String -> Case
parseTle l1 l2 =
  Case
    (read (cut 2 7 l1))
    Elements
      { elEpoch = epochFromYearDays year (number (cut 20 32 l1))
      , elBstar = impliedDecimal (cut 53 61 l1)
      , elInclo = number (cut 8 16 l2) * deg
      , elNodeo = number (cut 17 25 l2) * deg
      , elEcco = number ('.' : map (\c -> if c == ' ' then '0' else c) (cut 26 33 l2))
      , elArgpo = number (cut 34 42 l2) * deg
      , elMo = number (cut 43 51 l2) * deg
      , elNo = number (cut 52 63 l2) / (1440.0 / (2.0 * pi))
      }
  where
    yy = read (cut 18 20 l1) :: Int
    year = if yy < 57 then yy + 2000 else yy + 1900
    deg = pi / 180

-- | The expected results per satellite: time and the six numbers.
expected :: String -> Map.Map Int [(Double, [Double])]
expected = go Map.empty . lines
  where
    go m [] = m
    go m (l : ls)
      | [n, "xx"] <- words l =
          let (rows, rest) = break (\r -> case words r of [_, "xx"] -> True; _ -> False) ls
           in go (Map.insert (read n) [(read t, map read (take 6 vs)) | r <- rows, t : vs <- [words r], length vs >= 6] m) rest
      | otherwise = go m ls

main :: IO ()
main = do
  [tleFile, outFile] <- getArgs
  tle <- readFile tleFile
  out <- readFile outFile
  let cases = pairs [l | l <- lines tle, take 1 l `elem` ["1", "2"]]
      pairs (a : b : rest) = parseTle a b : pairs rest
      pairs _ = []
      reference = expected out
  totals <- mapM (check reference) cases
  let (compared, worstR, worstV, skipped) =
        foldl' (\(c, r, v, s) (c', r', v', s') -> (c + c', max r r', max v v', s + s')) (0 :: Int, 0, 0, 0 :: Int) totals
  printf "\n%d positions compared; largest difference %.3g mm in position, %.3g mm/s in velocity; %d errors\n"
    compared (worstR * 1e6) (worstV * 1e6) skipped

check :: Map.Map Int [(Double, [Double])] -> Case -> IO (Int, Double, Double, Int)
check reference (Case n el) = do
  let sat = sgp4init Improved el
      rows = Map.findWithDefault [] n reference
      results =
        [ sgp4 sat t (Left . show) (\x y z vx vy vz -> Right (dist [x, y, z] (take 3 ref), dist [vx, vy, vz] (drop 3 ref)))
        | (t, ref) <- rows
        ]
      good = [d | Right d <- results]
      errors = [e | Left e <- results]
      worst f = maximum (0 : map f good)
  printf "%5d %s %3d times  position %9.3g mm  velocity %9.3g mm/s%s\n"
    n (if isDeepSpace sat then "deep" else "near") (length good) (worst fst * 1e6) (worst snd * 1e6)
    (if null errors then "" else "  errors: " ++ unwords (take 2 errors))
  pure (length good, worst fst, worst snd, length errors)
  where
    dist a b = sqrt (sum [(p - q) ^ (2 :: Int) | (p, q) <- zip a b])
