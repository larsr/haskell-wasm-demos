-- | Descriptions of data sets: where a table comes from, how it is written,
-- and what each column holds, in which unit. A program describes the data it
-- reads with these, next to the code that reads it, so that the description
-- and the reading are kept together and can be listed.
module Table.Dataset
  ( Source (..), Column (..), Dataset (..)
  , column, describe
  ) where

import Data.List (intercalate)

-- | Who makes the data, and where it can be had.
data Source = Source
  { publisher :: String -- ^ who makes it
  , url :: String -- ^ where to get it
  , licence :: String -- ^ the terms, as far as known
  , citation :: String -- ^ what to write when it is used ("" if nothing is asked)
  }

-- | One column, or one field of a record.
data Column = Column
  { columnName :: String
  , unit :: String -- ^ "" for plain numbers, codes and text
  , meaning :: String
  }

column :: String -> String -> String -> Column
column = Column

-- | A data set: a name, what it is, its source, how its files are written,
-- and its columns.
data Dataset = Dataset
  { name :: String
  , about :: String
  , source :: Source
  , format :: String
  , columns :: [Column]
  }

-- | The description as text, for people.
describe :: Dataset -> String
describe d = unlines $
  [ name d, "  " ++ about d
  , "  from: " ++ publisher (source d) ++ ", " ++ url (source d)
  , "  terms: " ++ licence (source d) ]
  ++ [ "  cite: " ++ citation (source d) | not (null (citation (source d))) ]
  ++ [ "  format: " ++ format d ]
  ++ [ "  " ++ intercalate "" [ pad 22 (columnName c), pad 10 (unit c), meaning c ] | c <- columns d ]
  where pad k s = take (max k (length s + 1)) (s ++ repeat ' ')
