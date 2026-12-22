-- | Lists the data the predictions use: where each set comes from, and
-- what its columns mean (see "Predictions.Datasets").
--
-- Usage: datasets
module Main (main) where

import Predictions.Datasets (datasets)
import Table.Dataset (describe)

main :: IO ()
main = mapM_ (putStrLn . describe) datasets
