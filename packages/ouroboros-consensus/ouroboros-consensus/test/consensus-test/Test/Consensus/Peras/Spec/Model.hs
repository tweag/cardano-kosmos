{-# OPTIONS_GHC -w #-}
-- Copied from peras-simulation/src/Peras/Conformance/Model.hs of peras-design at
-- d7544876c62d0cf863607af8f4f3fad1232c9238 by scripts/vendor-peras-spec.sh. Do not edit.
{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE NamedFieldPuns #-}
{-# LANGUAGE RecordWildCards #-}
{-# LANGUAGE TypeOperators #-}
{-# OPTIONS_GHC -fno-warn-missing-pattern-synonym-signatures #-}
{-# OPTIONS_GHC -fno-warn-missing-signatures #-}
{-# OPTIONS_GHC -fno-warn-name-shadowing #-}
{-# OPTIONS_GHC -fno-warn-type-defaults #-}
{-# OPTIONS_GHC -fno-warn-unused-imports #-}
{-# OPTIONS_GHC -fno-warn-unused-matches #-}

module Test.Consensus.Peras.Spec.Model where

import Control.Monad (guard)
import Numeric.Natural (Natural)
import Test.Consensus.Peras.Spec.Block (Block (MkBlock, bodyHash, certificate, creatorId, leadershipProof, parentBlock, signature, slotNumber), Certificate (MkCertificate, blockRef, round, weight), PartyId, latestCert, tipHash)
import Test.Consensus.Peras.Spec.Chain (Chain, Vote (MkVote, blockHash, votingRound), certsFromChain, insertCert, insertVote, lastSlot, referenceRound, seenInCertificateRound)
import Test.Consensus.Peras.Spec.Params (PerasParams (MkPerasParams, perasA, perasB, perasK, perasL, perasLmax, perasR, perasRboot, perasU, perasWeights, perasΔ, perasτ), defaultPerasParams)
import Test.Consensus.Peras.Spec.Crypto (Hash (MkHash), Hashable (hash), emptyBS)
import Test.Consensus.Peras.Spec.Foreign (checkLeadershipProof, checkSignedBlock, checkSignedVote, createLeadershipProof, createMembershipProof, createSignedBlock, createSignedVote, mkParty)
import Test.Consensus.Peras.Spec.Numbering (RoundNumber (MkRoundNumber, getRoundNumber), SlotNumber (getSlotNumber), nextRound, nextSlot, slotInRound, slotToRound)
import Test.Consensus.Peras.Spec.Util (decP, decS, eqDec, ge, isYes, maximumBy, maybeToList)

import Control.Monad.Identity
import Data.Function (on)
import Data.Set (Set)
import qualified Data.Set as Set
import GHC.Integer
import Test.Consensus.Peras.Spec.Crypto (hash)
import Test.Consensus.Peras.Spec.Orphans ()
import Prelude hiding (round)

intToInteger :: Int -> Integer
intToInteger = fromIntegral

voterId :: Vote -> PartyId
voterId (MkVote _ p _ _ _) = p

data EnvAction
  = Tick
  | NewChain Chain
  | NewVote Vote
  | BadChain Chain
  | BadVote Vote
  deriving (Eq, Show)

genesisHash :: Hash Block
genesisHash = MkHash emptyBS

genesisChain :: Chain
genesisChain = []

sutId :: PartyId
sutId = 1

otherId :: PartyId
otherId = 2

seenBeforeStartOfRound ::
  PerasParams -> RoundNumber -> (Certificate, SlotNumber) -> Bool
seenBeforeStartOfRound params r (c, s) =
  getSlotNumber s <= getRoundNumber r * perasU params

chainWeight :: [Certificate] -> Chain -> Natural
chainWeight certs = chainWeight' 0
 where
  certificateBoost :: Block -> Natural
  certificateBoost block =
    sum
      ( map
          (\r -> weight r)
          (filter (\cert -> hash block == blockRef cert) certs)
      )
  chainWeight' :: Natural -> [Block] -> Natural
  chainWeight' accum [] = accum
  chainWeight' accum (block : blocks) =
    chainWeight' (accum + 1 + certificateBoost block) blocks

compareTip :: Chain -> Chain -> Ordering
compareTip [] [] = EQ
compareTip [] _ = LT
compareTip _ [] = GT
compareTip (block1 : blocks1) (block2 : blocks2) =
  case compare (slotNumber block1) (slotNumber block2) of
    EQ -> case compare (creatorId block1) (creatorId block2) of
      EQ -> compare (signature block1) (signature block2)
      y -> y
    x -> x

compareChains :: [Certificate] -> Chain -> Chain -> Ordering
compareChains certs chain1 chain2 =
  case compare (chainWeight certs chain1) (chainWeight certs chain2) of
    EQ -> compareTip chain1 chain2
    x -> x

preferredChain :: PerasParams -> [Certificate] -> [Chain] -> Chain
preferredChain params certs =
  maximumBy genesisChain (compareChains certs)

makeVote :: PerasParams -> SlotNumber -> Hash Block -> Vote
makeVote params slot h =
  createSignedVote
    (mkParty sutId [] [slotToRound params slot])
    (slotToRound params slot)
    h
    ( createMembershipProof
        (slotToRound params slot)
        [mkParty sutId [] [slotToRound params slot]]
    )
    1

data NodeModel = NodeModel
  { clock :: SlotNumber
  , protocol :: PerasParams
  , allChains :: [Chain]
  , allVotes :: [Vote]
  , allSeenCerts :: [Certificate]
  , certSeenSlots :: [(Certificate, SlotNumber)]
  }
  deriving (Eq, Show)

rFromSlot :: NodeModel -> RoundNumber
rFromSlot s = slotToRound (protocol s) (clock s)

cert' :: NodeModel -> Maybe Certificate
cert' s = latestCert (allSeenCerts s)

pref :: NodeModel -> Chain
pref s = preferredChain (protocol s) (allSeenCerts s) (allChains s)

certS :: NodeModel -> Maybe Certificate
certS s = latestCert (certsFromChain (pref s))

certificateFirstSeen ::
  NodeModel -> Certificate -> Maybe SlotNumber
certificateFirstSeen s cert = lookup cert (certSeenSlots s)

recordCertSeen ::
  SlotNumber ->
  Certificate ->
  [(Certificate, SlotNumber)] ->
  [(Certificate, SlotNumber)]
recordCertSeen slot cert seen =
  if any (\entry -> fst entry == cert) seen
    then seen
    else (cert, slot) : seen

testParams :: PerasParams
testParams =
  MkPerasParams
    5
    (perasA defaultPerasParams)
    1
    1
    1
    (perasLmax defaultPerasParams)
    1
    (Just 1)
    (perasB defaultPerasParams)
    0
    0
    (perasWeights defaultPerasParams)

initialModelState :: NodeModel
initialModelState = NodeModel 1 testParams [genesisChain] [] [] []

chainExtends :: Hash Block -> Certificate -> Chain -> Bool
chainExtends h c =
  any (\block -> hash block == blockRef c)
    . dropWhile (\block' -> hash block' /= h)

extends :: Hash Block -> Certificate -> [Chain] -> Bool
extends h cert chain =
  if blockRef cert == genesisHash
    then True
    else any (chainExtends h cert) chain

votingChain :: NodeModel -> Chain
votingChain s =
  filter
    ( \case
        b ->
          getSlotNumber (slotNumber b) + perasL (protocol s)
            < getSlotNumber (clock s)
    )
    (pref s)

votingBlockHash :: NodeModel -> Hash Block
votingBlockHash s = tipHash (votingChain s)

addChain' :: NodeModel -> Chain -> NodeModel
addChain' s c =
  NodeModel
    (clock s)
    (protocol s)
    (c : allChains s)
    (allVotes s)
    (foldr insertCert (allSeenCerts s) (certsFromChain c))
    ( foldr
        (recordCertSeen (clock s))
        (certSeenSlots s)
        (certsFromChain c)
    )

voteWeight :: PerasParams -> Vote -> Natural
voteWeight params v =
  case lookup (voterId v) (perasWeights params) of
    Just w -> fromIntegral w
    Nothing -> 1

newQuora ::
  (Vote -> Natural) ->
  Natural ->
  Natural ->
  [Certificate] ->
  [Vote] ->
  [Certificate]
newQuora _ _ _ _ [] = []
newQuora weightOf boost quorum priorCerts (vote : votes) =
  if not
    ( any
        ( \cert ->
            votingRound vote == round cert && blockHash vote == blockRef cert
        )
        priorCerts
    )
    && sum
      ( map
          weightOf
          ( vote
              : filter
                ( \vote' ->
                    votingRound vote == votingRound vote'
                      && blockHash vote == blockHash vote'
                )
                votes
          )
      )
      >= quorum
    then
      MkCertificate (votingRound vote) (blockHash vote) boost
        : newQuora
          weightOf
          boost
          quorum
          ( MkCertificate (votingRound vote) (blockHash vote) boost
              : priorCerts
          )
          ( filter
              ( not
                  . \vote' ->
                    votingRound vote == votingRound vote'
                      && blockHash vote == blockHash vote'
              )
              votes
          )
    else
      newQuora
        weightOf
        boost
        quorum
        priorCerts
        ( filter
            ( not
                . \vote' ->
                  votingRound vote == votingRound vote'
                    && blockHash vote == blockHash vote'
            )
            votes
        )

certsFromQuorum :: NodeModel -> [Certificate]
certsFromQuorum s =
  newQuora
    (voteWeight (protocol s))
    (fromIntegral (perasB (protocol s)))
    (fromIntegral (perasτ (protocol s)))
    (allSeenCerts s)
    (allVotes s)

addVote' :: NodeModel -> Vote -> NodeModel
addVote' s v =
  NodeModel
    (clock s)
    (protocol s)
    (allChains s)
    (insertVote v (allVotes s))
    ( foldr
        insertCert
        (allSeenCerts s)
        ( certsFromQuorum
            ( NodeModel
                (clock s)
                (protocol s)
                (allChains s)
                (insertVote v (allVotes s))
                (allSeenCerts s)
                (certSeenSlots s)
            )
        )
    )
    ( foldr
        (recordCertSeen (clock s))
        (certSeenSlots s)
        ( certsFromQuorum
            ( NodeModel
                (clock s)
                (protocol s)
                (allChains s)
                (insertVote v (allVotes s))
                (allSeenCerts s)
                (certSeenSlots s)
            )
        )
    )

hasVoted :: PartyId -> RoundNumber -> NodeModel -> Bool
hasVoted p r s =
  any (\v -> p == voterId v && r == votingRound v) (allVotes s)

(===) :: RoundNumber -> RoundNumber -> Bool
x === y = x == y

vr1AFor :: NodeModel -> Maybe Certificate -> Bool
vr1AFor s Nothing = False
vr1AFor s (Just cert) =
  decP
    (rFromSlot s === nextRound (round cert))
    ( seenInCertificateRound
        (fromIntegral (perasU (protocol s)))
        (fromIntegral (perasΔ (protocol s)))
        cert
        (certificateFirstSeen s cert)
    )

vr1A :: NodeModel -> Bool
vr1A s = vr1AFor s (cert' s)

extendsDec :: Hash Block -> Certificate -> [Chain] -> Bool
extendsDec h c ch = extends h c ch

vr1BFor :: NodeModel -> Maybe Certificate -> Bool
vr1BFor s Nothing = False
vr1BFor s (Just cert) =
  extendsDec (votingBlockHash s) cert (allChains s)

vr1B :: NodeModel -> Bool
vr1B s = vr1BFor s (cert' s)

vr2AFor :: NodeModel -> Maybe Certificate -> Bool
vr2AFor s Nothing = True
vr2AFor s (Just cert) =
  ge
    (getRoundNumber (rFromSlot s))
    (getRoundNumber (round cert) + perasR (protocol s))

vr2A :: NodeModel -> Bool
vr2A s = vr2AFor s (cert' s)

restartRound :: NodeModel -> Maybe RoundNumber
restartRound s =
  referenceRound
    (fmap MkRoundNumber (perasRboot (protocol s)))
    (fmap (\r -> round r) (certS s))

vr2BFor :: NodeModel -> Maybe RoundNumber -> Bool
vr2BFor s Nothing = False
vr2BFor s (Just ref) =
  decP
    (ge (getRoundNumber (rFromSlot s)) (getRoundNumber ref))
    ( eqDec
        ( mod
            (fromIntegral (getRoundNumber (rFromSlot s)))
            (fromIntegral (perasK (protocol s)))
        )
        ( mod
            (fromIntegral (getRoundNumber ref))
            (fromIntegral (perasK (protocol s)))
        )
    )

vr2B :: NodeModel -> Bool
vr2B s = vr2BFor s (restartRound s)

vr3 :: NodeModel -> Bool
vr3 s =
  decP
    (ge (getSlotNumber (clock s)) (perasL (protocol s)))
    ( ge
        (getSlotNumber (lastSlot (votingChain s)) + perasLmax (protocol s))
        (getSlotNumber (clock s))
    )

checkVotingRules :: NodeModel -> Bool
checkVotingRules s =
  decP
    (decS (decP (vr1A s) (vr1B s)) (decP (vr2A s) (vr2B s)))
    (vr3 s)

checkVoteFromSut :: Vote -> Bool
checkVoteFromSut (MkVote _ c _ _ _) = c == sutId

checkVoteNotFromSut :: Vote -> Bool
checkVoteNotFromSut = not . checkVoteFromSut

checkVoteFromOther :: Vote -> Bool
checkVoteFromOther (MkVote _ c _ _ _) = c == otherId

checkBlockFromSut :: Block -> Bool
checkBlockFromSut (MkBlock _ c _ _ _ _ _) = c == sutId

checkBlockNotFromSut :: Block -> Bool
checkBlockNotFromSut = not . checkBlockFromSut

checkBlockFromOther :: Block -> Bool
checkBlockFromOther (MkBlock _ c _ _ _ _ _) = c == otherId

makeVote' :: NodeModel -> Maybe Vote
makeVote' s =
  do
    guard (isYes $ checkVotingRules s)
    guard (votingBlockHash s /= genesisHash)
    guard
      ( slotToRound (protocol s) (clock s)
          == votingRound (makeVote (protocol s) (clock s) (votingBlockHash s))
      )
    guard
      ( checkVoteFromSut
          (makeVote (protocol s) (clock s) (votingBlockHash s))
      )
    pure (makeVote (protocol s) (clock s) (votingBlockHash s))

type SutIsVoter = RoundNumber -> Bool

voteInState :: SutIsVoter -> NodeModel -> Maybe Vote
voteInState sutIsVoter s =
  do
    guard (sutIsVoter (rFromSlot s))
    guard (slotInRound (protocol s) (clock s) == 0)
    makeVote' s

votesInState :: SutIsVoter -> NodeModel -> [Vote]
votesInState sutIsVoter = maybeToList . voteInState sutIsVoter

type SutIsSlotLeader = SlotNumber -> Bool

newerThan :: Certificate -> Maybe Certificate -> Bool
newerThan _ Nothing = True
newerThan cert (Just onChain) =
  getRoundNumber (round onChain) < getRoundNumber (round cert)

needCertFor :: NodeModel -> Maybe Certificate -> Maybe Certificate
needCertFor s Nothing = Nothing
needCertFor s (Just cert) =
  if not
    ( any
        ( \c ->
            getRoundNumber (round c) + 2
              == getRoundNumber (slotToRound (protocol s) (clock s))
        )
        (allSeenCerts s)
    )
    && getRoundNumber (slotToRound (protocol s) (clock s))
      <= perasA (protocol s) + getRoundNumber (round cert)
    && newerThan cert (certS s)
    then Just cert
    else Nothing

needCert' :: NodeModel -> Maybe Certificate
needCert' s = needCertFor s (cert' s)

validCertificates :: PerasParams -> Chain -> Bool
validCertificates params =
  all (\c -> weight c == fromIntegral (perasB params))
    . certsFromChain

chainInState :: SutIsSlotLeader -> NodeModel -> Maybe Chain
chainInState sutIsSlotLeader s =
  do
    guard (sutIsSlotLeader (clock s))
    guard (slotNumber block == clock s)
    guard (checkBlockFromSut block)
    guard (parentBlock block == tipHash rest)
    guard (rest == pref s)
    guard (checkSignedBlock block)
    guard (checkLeadershipProof (leadershipProof block))
    guard (lastSlot rest < slotNumber block)
    guard (bodyHash block == hash [])
    guard (certificate block == needCert' s)
    pure (block : rest)
 where
  rest :: Chain
  rest = pref s
  block :: Block
  block =
    createSignedBlock
      (mkParty sutId [] [])
      (clock s)
      (tipHash rest)
      (needCert' s)
      (createLeadershipProof (clock s) [mkParty sutId [] []])
      (MkHash emptyBS)

chainsInState :: SutIsSlotLeader -> NodeModel -> [Chain]
chainsInState sutIsSlotLeader =
  maybeToList . chainInState sutIsSlotLeader

hasEquivocatedBlock :: NodeModel -> Chain -> Bool
hasEquivocatedBlock s =
  any
    ( \block ->
        any
          ( any
              ( \block' ->
                  slotNumber block == slotNumber block'
                    && creatorId block == creatorId block'
              )
          )
          (allChains s)
    )

transition ::
  (SutIsSlotLeader, SutIsVoter) ->
  NodeModel ->
  EnvAction ->
  Maybe (([Chain], [Vote]), NodeModel)
transition (sutIsSlotLeader, sutIsVoter) s Tick =
  Just
    (
      ( chainsInState
          sutIsSlotLeader
          ( NodeModel
              (nextSlot (clock s))
              (protocol s)
              (allChains s)
              (allVotes s)
              (allSeenCerts s)
              (certSeenSlots s)
          )
      , votesInState
          sutIsVoter
          ( NodeModel
              (nextSlot (clock s))
              (protocol s)
              (allChains s)
              (allVotes s)
              (allSeenCerts s)
              (certSeenSlots s)
          )
      )
    , NodeModel
        (nextSlot (clock s))
        (protocol s)
        ( chainsInState
            sutIsSlotLeader
            ( NodeModel
                (nextSlot (clock s))
                (protocol s)
                (allChains s)
                (allVotes s)
                (allSeenCerts s)
                (certSeenSlots s)
            )
            ++ allChains s
        )
        ( foldr
            insertVote
            (allVotes s)
            ( votesInState
                sutIsVoter
                ( NodeModel
                    (nextSlot (clock s))
                    (protocol s)
                    (allChains s)
                    (allVotes s)
                    (allSeenCerts s)
                    (certSeenSlots s)
                )
            )
        )
        ( foldr
            insertCert
            (allSeenCerts s)
            ( certsFromQuorum
                ( NodeModel
                    (nextSlot (clock s))
                    (protocol s)
                    ( chainsInState
                        sutIsSlotLeader
                        ( NodeModel
                            (nextSlot (clock s))
                            (protocol s)
                            (allChains s)
                            (allVotes s)
                            (allSeenCerts s)
                            (certSeenSlots s)
                        )
                        ++ allChains s
                    )
                    ( foldr
                        insertVote
                        (allVotes s)
                        ( votesInState
                            sutIsVoter
                            ( NodeModel
                                (nextSlot (clock s))
                                (protocol s)
                                (allChains s)
                                (allVotes s)
                                (allSeenCerts s)
                                (certSeenSlots s)
                            )
                        )
                    )
                    (allSeenCerts s)
                    (certSeenSlots s)
                )
            )
        )
        ( foldr
            (recordCertSeen (nextSlot (clock s)))
            (certSeenSlots s)
            ( certsFromQuorum
                ( NodeModel
                    (nextSlot (clock s))
                    (protocol s)
                    ( chainsInState
                        sutIsSlotLeader
                        ( NodeModel
                            (nextSlot (clock s))
                            (protocol s)
                            (allChains s)
                            (allVotes s)
                            (allSeenCerts s)
                            (certSeenSlots s)
                        )
                        ++ allChains s
                    )
                    ( foldr
                        insertVote
                        (allVotes s)
                        ( votesInState
                            sutIsVoter
                            ( NodeModel
                                (nextSlot (clock s))
                                (protocol s)
                                (allChains s)
                                (allVotes s)
                                (allSeenCerts s)
                                (certSeenSlots s)
                            )
                        )
                    )
                    (allSeenCerts s)
                    (certSeenSlots s)
                )
            )
        )
    )
transition _ _ (NewChain []) = Nothing
transition _ s (NewChain (block : rest)) =
  do
    guard (certificate block == needCert' s)
    guard (validCertificates (protocol s) (block : rest))
    guard (slotNumber block == clock s)
    guard (checkBlockFromOther block)
    guard (parentBlock block == tipHash rest)
    guard (rest == pref s)
    guard (checkSignedBlock block)
    guard (checkLeadershipProof (leadershipProof block))
    guard (lastSlot rest < slotNumber block)
    guard (bodyHash block == hash [])
    Just
      ( ([], [])
      , NodeModel
          (clock s)
          (protocol s)
          ((block : rest) : allChains s)
          (allVotes s)
          (foldr insertCert (allSeenCerts s) (certsFromChain (block : rest)))
          ( foldr
              (recordCertSeen (clock s))
              (certSeenSlots s)
              (certsFromChain (block : rest))
          )
      )
transition _ s (NewVote v) =
  do
    guard (slotInRound (protocol s) (clock s) == 0)
    guard (slotToRound (protocol s) (clock s) == votingRound v)
    guard (checkSignedVote v)
    guard (checkVoteFromOther v)
    guard (isYes $ checkVotingRules s)
    guard (votingBlockHash s == blockHash v)
    Just (([], []), addVote' s v)
transition _ s (BadChain blocks) =
  do
    guard
      ( hasEquivocatedBlock s blocks
          || not (validCertificates (protocol s) blocks)
      )
    Just (([], []), s)
transition _ s (BadVote v) =
  do
    guard (hasVoted (voterId v) (votingRound v) s)
    Just (([], []), s)
