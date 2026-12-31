{-# LANGUAGE NamedFieldPuns #-}
{-# LANGUAGE OverloadedStrings #-}

-- | Evaluate the Peras rules of the Agda model on many cases and print them as JSON.
--
-- ../rules.py evaluates the rules again on what the nodes trace. It is tested
-- against these results, so that it is not one more interpretation of the design.
-- See generate.sh.
module Main (main) where

import Data.Aeson (Value, encode, object, (.=))
import Data.Bits (shiftR, xor)
import qualified Data.ByteString.Char8 as BS8
import qualified Data.ByteString.Lazy.Char8 as LBS8
import Data.List (intercalate, nub, sort)
import Data.Word (Word64)
import Test.Consensus.Peras.Spec.Block
import Test.Consensus.Peras.Spec.Crypto
import Test.Consensus.Peras.Spec.Model
import Test.Consensus.Peras.Spec.Numbering
import Test.Consensus.Peras.Spec.Orphans ()
import Test.Consensus.Peras.Spec.Params
import Prelude hiding (round)

main :: IO ()
main = do
  putStrLn "{\"voting\": ["
  putStrLn . intercalate ",\n" $ LBS8.unpack . encode . votingCase <$> [1 .. 1000]
  putStrLn "], \"inclusion\": ["
  putStrLn . intercalate ",\n" $ LBS8.unpack . encode . inclusionCase <$> [1 .. 500]
  putStrLn "]}"

-- | The n-th pseudo-random number of a case, in a range. The same on any platform.
pick :: Int -> Int -> (Integer, Integer) -> Integer
pick seed n (lo, hi) = lo + toInteger (mix (mix (fromIntegral seed * 0x9E3779B97F4A7C15) + fromIntegral n) `mod` fromInteger (hi - lo + 1))
 where
  mix :: Word64 -> Word64
  mix z0 =
    let z1 = (z0 `xor` (z0 `shiftR` 30)) * 0xBF58476D1CE4E5B9
        z2 = (z1 `xor` (z1 `shiftR` 27)) * 0x94D049BB133111EB
     in z2 `xor` (z2 `shiftR` 31)

blockHash' :: Int -> Hash Block
blockHash' = MkHash . BS8.pack . show

toBlocks :: [Integer] -> Maybe Certificate -> [Block]
toBlocks slots cert =
  reverse
    [ MkBlock
        { slotNumber = MkSlotNumber s
        , creatorId = 1
        , parentBlock = if i == 0 then genesisHash else blockHash' (i - 1)
        , certificate = if i == 0 then cert else Nothing
        , leadershipProof = MkLeadershipProof ""
        , signature = MkSignature (BS8.pack (show i))
        , bodyHash = MkHash ""
        }
    | (i, s) <- zip [0 ..] slots
    ]

votingCase :: Int -> Value
votingCase seed =
  object
    [ "roundLength" .= u
    , "ignoranceRounds" .= perasR params
    , "cooldownRounds" .= perasK params
    , "blockMinSlots" .= perasL params
    , "blockMaxSlots" .= perasLmax params
    , "certArrivalThreshold" .= perasΔ params
    , "bootstrapRound" .= perasRboot params
    , "round" .= now
    , "chain" .= slots
    , "seen" .= fmap (\(r, t, a) -> object ["round" .= r, "block" .= t, "arrivalSlot" .= a]) seen
    , "onChain" .= onChain
    , "expected"
        .= object
          [ "candidate" .= candidate
          , "VR-1A" .= vr1A state
          , "VR-1B" .= vr1B state
          , "VR-2A" .= vr2A state
          , "VR-2B" .= vr2B state
          , "VR-3" .= vr3 state
          , "vote" .= checkVotingRules state
          ]
    ]
 where
  p = pick seed
  u = p 0 (1, 8)
  now = p 1 (0, 12)
  params =
    defaultPerasParams
      { perasU = u
      , perasR = p 2 (1, 4)
      , perasK = p 3 (1, 5)
      , perasL = p 4 (0, 8)
      , perasLmax = perasL params + p 5 (0, 15)
      , perasΔ = p 6 (0, u)
      , perasRboot = if p 7 (0, 2) == 0 then Nothing else Just (p 8 (0, 10))
      }
  start = now * u
  slots = sort . nub $ [p (20 + i) (1, max 1 start) | i <- [1 .. fromInteger (p 9 (0, 6))]]
  -- The block a certificate is for: its position on the chain, or none of it
  target
    | null slots || p 10 (0, 4) == 0 = Nothing
    | otherwise = Just (fromInteger (p 11 (0, toInteger (length slots) - 1))) :: Maybe Int
  seenRound = if p 12 (0, 1) == 0 then max 0 (now - 1) else p 13 (0, now)
  seen
    | p 14 (0, 5) == 0 = Nothing
    | otherwise = Just (seenRound, target, seenRound * u + p 15 (0, 2 * u))
  onChain
    | null slots || p 16 (0, 3) == 0 = Nothing
    | otherwise = Just (if p 17 (0, 1) == 0 then max 0 (now - perasK params) else p 18 (0, now))
  specCert (r, t, _) = MkCertificate (MkRoundNumber r) (maybe (MkHash "elsewhere") blockHash' t) 1
  state =
    initialModelState
      { clock = MkSlotNumber start
      , protocol = params
      , allChains = [toBlocks slots ((\r -> MkCertificate (MkRoundNumber r) genesisHash 1) <$> onChain)]
      , allSeenCerts = maybe [] (pure . specCert) seen
      , certSeenSlots = maybe [] (\c@(_, _, a) -> [(specCert c, MkSlotNumber a)]) seen
      }
  candidate = lookup (votingBlockHash state) [(blockHash' i, i) | i <- [0 .. length slots - 1]]

inclusionCase :: Int -> Value
inclusionCase seed =
  object
    [ "certMaxRounds" .= perasA params
    , "round" .= now
    , "certs" .= certs
    , "onChain" .= onChain
    , "expected" .= (getRoundNumber . round <$> needCert' state)
    ]
 where
  p = pick (seed + 1000000)
  -- The node never includes a certificate in rounds 0 and 1, the model can.
  now = p 0 (2, 14)
  params = defaultPerasParams{perasU = 5, perasA = p 1 (1, 6)}
  certs = sort . nub $ [p (20 + i) (0, now) | i <- [1 .. fromInteger (p 2 (1, 5))]]
  onChain = if p 3 (0, 2) == 0 then Nothing else Just (p 4 (0, now))
  cert r = MkCertificate (MkRoundNumber r) genesisHash 1
  state =
    initialModelState
      { clock = MkSlotNumber (now * 5)
      , protocol = params
      , allChains = [toBlocks [1] (cert <$> onChain)]
      , allSeenCerts = cert <$> certs
      }
