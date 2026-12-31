{-# OPTIONS_GHC -w #-}
-- Copied from peras-simulation/src/Peras/Chain.hs of peras-design at
-- d7544876c62d0cf863607af8f4f3fad1232c9238 by scripts/vendor-peras-spec.sh. Do not edit.
{-# LANGUAGE DeriveGeneric #-}
{-# OPTIONS_GHC -fno-warn-missing-pattern-synonym-signatures #-}
{-# OPTIONS_GHC -fno-warn-missing-signatures #-}
{-# OPTIONS_GHC -fno-warn-name-shadowing #-}
{-# OPTIONS_GHC -fno-warn-type-defaults #-}
{-# OPTIONS_GHC -fno-warn-unused-imports #-}
{-# OPTIONS_GHC -fno-warn-unused-matches #-}

module Test.Consensus.Peras.Spec.Chain where

import Data.Maybe (mapMaybe)
import Numeric.Natural (Natural)
import Test.Consensus.Peras.Spec.Block (Block (certificate, slotNumber), Certificate (round), PartyId)
import Test.Consensus.Peras.Spec.Crypto (Hash, MembershipProof, Signature)
import Test.Consensus.Peras.Spec.Numbering (RoundNumber (getRoundNumber), SlotNumber (MkSlotNumber, getSlotNumber))
import Test.Consensus.Peras.Spec.Util (decP, ge)

import GHC.Generics (Generic)
import Prelude hiding (round)

type VotingWeight = Natural

data Vote = MkVote
  { votingRound :: RoundNumber
  , creatorId :: PartyId
  , proofM :: MembershipProof
  , blockHash :: Hash Block
  , signature :: Signature
  }
  deriving (Generic)

instance Eq Vote where
  x == y =
    votingRound x == votingRound y
      && creatorId x == creatorId y
      && proofM x == proofM y
      && blockHash x == blockHash y
      && signature x == signature y

sameVoter :: Vote -> Vote -> Bool
sameVoter (MkVote r₁ p₁ _ _ _) (MkVote r₂ p₂ _ _ _) =
  p₁ == p₂ && r₁ == r₂

insertVote :: Vote -> [Vote] -> [Vote]
insertVote v vs = if any (sameVoter v) vs then vs else v : vs

type Chain = [Block]

certsFromChain :: Chain -> [Certificate]
certsFromChain = mapMaybe (\r -> certificate r)

seenInCertificateRound ::
  Natural -> Natural -> Certificate -> Maybe SlotNumber -> Bool
seenInCertificateRound u delta cert Nothing = False
seenInCertificateRound u delta cert (Just seen) =
  decP
    ( ge
        (getSlotNumber seen)
        (getRoundNumber (round cert) * fromIntegral u)
    )
    ( ge
        (getRoundNumber (round cert) * fromIntegral u + fromIntegral delta)
        (getSlotNumber seen)
    )

referenceRound ::
  Maybe RoundNumber -> Maybe RoundNumber -> Maybe RoundNumber
referenceRound Nothing onChain = onChain
referenceRound (Just boot) Nothing = Just boot
referenceRound (Just boot) (Just onChain) = Just (max boot onChain)

insertCert :: Certificate -> [Certificate] -> [Certificate]
insertCert cert [] = [cert]
insertCert cert (cert' : certs) =
  if cert == cert'
    then cert' : certs
    else cert' : insertCert cert certs

lastSlot :: Chain -> SlotNumber
lastSlot = foldr max (MkSlotNumber 0) . map (\r -> slotNumber r)

foldl1Maybe :: (a -> a -> a) -> [a] -> Maybe a
foldl1Maybe f xs =
  foldl
    ( \m y ->
        Just
          ( case m of
              Nothing -> y
              Just x -> f x y
          )
    )
    Nothing
    xs

prefix :: [Block] -> [Block] -> [Block] -> [Block]
prefix acc (x : xs) (y : ys) =
  if x == y then prefix (x : acc) xs ys else reverse acc
prefix acc _ _ = reverse acc

commonPrefix :: [Chain] -> [Block]
commonPrefix chains =
  case listPrefix of
    Nothing -> []
    Just bs -> reverse bs
 where
  listPrefix :: Maybe [Block]
  listPrefix = foldl1Maybe (prefix []) (map reverse chains)
