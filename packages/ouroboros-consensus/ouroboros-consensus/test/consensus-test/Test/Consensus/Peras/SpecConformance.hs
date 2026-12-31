{-# LANGUAGE DataKinds #-}
{-# LANGUAGE NamedFieldPuns #-}
{-# LANGUAGE RankNTypes #-}
{-# LANGUAGE ScopedTypeVariables #-}
{-# LANGUAGE TypeApplications #-}

-- | Compare the Peras rules with the executable model of the specification.
--
-- The model ("Test.Consensus.Peras.Spec.Model") is written in Agda and translated
-- to Haskell. Unlike the models in "Test.Consensus.Peras.Voting.Rules" and
-- "Test.Consensus.Peras.Cert.Inclusion", it was not written after the
-- implementation. It also starts from the chain, so that computing the inputs of the
-- rules ('perasChainAtCandidateBlock', 'mkPerasVotingView') is tested as well.
--
-- The generators stay within the assumptions under which both should agree:
--
-- * The previous round's certificate does not arrive before its round starts. The
--   model rejects such a certificate for VR-1A, the implementation does not.
-- * The immutable tip is older than any block that is too young to be voted for.
-- * A certificate for a block that is not on our chain is not for a block older than
--   the immutable tip. The implementation assumes such a block to be on our chain.
-- * Certificates are only included from round 2 on. The implementation never
--   includes one before, the model can.
--
-- Votes and certificates go through the databases of the implementation
-- ("Ouroboros.Consensus.Storage.PerasVoteDB",
-- "Ouroboros.Consensus.Storage.PerasCertDB"). Differences that are left out:
--
-- * If two blocks reach a quorum in one round, the model has a certificate for each.
--   The implementation reports an error and drops the vote. 'prop_votes' checks that
--   it does so in exactly these cases, and then drops the vote in the model as well.
-- * Between chains of the same weight, the model prefers the one with the later tip.
--   The implementation leaves that to the protocol. 'prop_chains' only checks that
--   the implementation sees a tie as well.
-- * The model takes certificates from blocks. The implementation does not, see the
--   unit tests of the ChainDB.
module Test.Consensus.Peras.SpecConformance (tests) where

import Control.Monad (foldM, join)
import Control.Monad.IOSim (runSimOrThrow)
import Control.Tracer (nullTracer)
import Data.Bifunctor (first)
import qualified Data.ByteString.Char8 as BS8
import Data.Containers.NonEmpty (HasNonEmpty (..))
import Data.List (nub, sort, (\\))
import qualified Data.List.NonEmpty as NE
import qualified Data.Map.Strict as Map
import Data.Maybe (isJust, isNothing)
import Data.Ratio ((%))
import qualified Data.Set as Set
import qualified Data.Set.NonEmpty as NESet
import Data.Word (Word64)
import Ouroboros.Consensus.Block
import Ouroboros.Consensus.Block.SupportsPeras
import Ouroboros.Consensus.BlockchainTime
  ( RelativeTime (..)
  , slotLengthFromSec
  )
import Ouroboros.Consensus.BlockchainTime.WallClock.Types (WithArrivalTime (..))
import Ouroboros.Consensus.Committee.Types (PoolId)
import Ouroboros.Consensus.Config (topLevelConfigBlock)
import Ouroboros.Consensus.HardFork.History (Summary, neverForksSummary)
import Ouroboros.Consensus.Peras.Cert.Inclusion
  ( PerasCertInclusionRulesDecision (..)
  , mkPerasCertInclusionView
  , needCert
  )
import Ouroboros.Consensus.Peras.Cert.Mock (MockPerasCert (..))
import Ouroboros.Consensus.Peras.Context (mockPerasEpochContextResolverHandle)
import Ouroboros.Consensus.Peras.Crypto.Mock (VotingCommittee (..), unsafeIntToSeatIndex)
import Ouroboros.Consensus.Peras.Params
  ( PerasQuorumWeightThreshold (..)
  , PerasQuorumWeightThresholdSafetyMargin (..)
  )
import Ouroboros.Consensus.Peras.Vote.Mock (MockPerasVote (..))
import Ouroboros.Consensus.Peras.Voting.Rules
import Ouroboros.Consensus.Peras.Voting.View
import Ouroboros.Consensus.Protocol.Abstract (shouldSwitch)
import qualified Ouroboros.Consensus.Storage.PerasCertDB as PerasCertDB
import Ouroboros.Consensus.Storage.PerasVoteDB (AddPerasVoteResult (..), PerasVoteDbError (..))
import qualified Ouroboros.Consensus.Storage.PerasVoteDB as PerasVoteDB
import Ouroboros.Consensus.Util.AnchoredFragment
  ( compareAnchoredFragments
  , preferAnchoredCandidate
  )
import Ouroboros.Consensus.Util.IOLike (IOLike, atomically, throwIO, try)
import Ouroboros.Consensus.Util.Pred (Evidence (..), Pred, evalPred)
import Ouroboros.Consensus.Util.STM (WithFingerprint (..))
import Ouroboros.Network.AnchoredFragment (AnchoredFragment)
import qualified Ouroboros.Network.AnchoredFragment as AF
import qualified Test.Consensus.Peras.Spec.Block as Spec
import qualified Test.Consensus.Peras.Spec.Chain as Spec (Vote (MkVote), insertCert)
import qualified Test.Consensus.Peras.Spec.Crypto as Spec
import qualified Test.Consensus.Peras.Spec.Model as Spec
import qualified Test.Consensus.Peras.Spec.Numbering as Spec
import qualified Test.Consensus.Peras.Spec.Params as Spec
import Test.Tasty (TestTree, testGroup)
import Test.Tasty.QuickCheck
import Test.Util.Committee (mkPoolId)
import Test.Util.Orphans.IOLike ()
import Test.Util.TestBlock
  ( TestBlock
  , firstBlock
  , modifyFork
  , singleNodeTestConfig
  , successorBlock
  , tbSlot
  )
import Test.Util.TestEnv (adjustQuickCheckTests)

tests :: TestTree
tests =
  adjustQuickCheckTests (* 1000) $
    testGroup
      "Conformance to the specification"
      [ testProperty "voting" prop_voting
      , testProperty "certificate inclusion" prop_inclusion
      , testProperty "vote aggregation" prop_votes
      , testProperty "chain selection" prop_chains
      ]

{-------------------------------------------------------------------------------
  Setups
-------------------------------------------------------------------------------}

data Params = Params
  { u, l, lMax, x, r, k, a :: Word64
  , boot :: Maybe Word64
  }
  deriving Show

-- | The block that a certificate is for
data Target
  = Genesis
  | -- | A block of our chain, by its position
    OnChain Int
  | -- | A block that is not on our chain, by its slot
    OffChain Word64
  deriving (Eq, Show)

data Cert = Cert
  { certRound :: Word64
  , certTarget :: Target
  , certArrival :: Word64
  -- ^ In slots after the start of the round of the certificate
  }
  deriving Show

data VotingSetup = VotingSetup
  { params :: Params
  , now :: Word64
  -- ^ The current round
  , chain :: [Word64]
  -- ^ The slots of the blocks of our chain, oldest first
  , immutable :: Int
  -- ^ How many of these blocks are immutable
  , seen :: Maybe Cert
  -- ^ The latest certificate seen
  , onChain :: Maybe Word64
  -- ^ The round of the latest certificate on our chain
  }
  deriving Show

genParams :: Gen Params
genParams = do
  u <- choose (1, 10)
  l <- choose (0, 12)
  lMax <- (l +) <$> choose (0, 20)
  x <- choose (0, u)
  r <- choose (1, 4)
  k <- choose (1, 5)
  a <- choose (1, 6)
  boot <- frequency [(1, pure Nothing), (2, Just <$> choose (0, 12))]
  pure Params{u, l, lMax, x, r, k, a, boot}

genVotingSetup :: Gen VotingSetup
genVotingSetup = do
  params@Params{u, l, r, k} <- genParams
  now <- choose (0, 14)
  let start = now * u
      -- Prefer slots around the limits for the age of a block.
      slotGen =
        frequency
          [ (2, choose (1, max 1 start))
          , (1, near (start `monus` l))
          , (1, near (start `monus` lMax params))
          ]
      near s = max 1 . min (max 1 start) <$> choose (s `monus` 2, s + 2)
  chain <- Set.toAscList . Set.fromList <$> (flip vectorOf slotGen =<< choose (0, 8))
  immutable <- choose (0, length $ takeWhile (\s -> s + l < start) chain)
  let immutableSlot = if immutable == 0 then 0 else chain !! (immutable - 1)
      recentRound =
        frequency
          [ (3, pure $ now `monus` 1)
          , (2, pure $ now `monus` r)
          , (3, choose (0, now))
          ]
      genTarget =
        frequency $
          [(1, pure Genesis) | immutable == 0]
            ++ [(6, OnChain <$> choose (0, length chain - 1)) | not (null chain)]
            ++ [(2, OffChain <$> choose (max 1 immutableSlot, max 1 $ max immutableSlot start))]
      genCert = Cert <$> recentRound <*> genTarget <*> choose (0, 2 * u)
  seen <- frequency [(1, pure Nothing), (6, Just <$> genCert)]
  -- After a restart, the latest certificate seen can be older than the one on
  -- chain, or missing.
  onChain <-
    frequency
      [ (1, pure Nothing)
      , (3, Just <$> choose (0, now))
      , (3, pure . Just $ now `monus` k)
      ]
  pure VotingSetup{params, now, chain, immutable, seen, onChain}

monus :: Word64 -> Word64 -> Word64
monus m n = if m > n then m - n else 0

{-------------------------------------------------------------------------------
  Setups as inputs of the implementation
-------------------------------------------------------------------------------}

toParams :: Params -> PerasParams TestBlock
toParams Params{l, x, r, k, a, boot} =
  defaultPerasParams
    { perasBlockMinSlots = PerasBlockMinSlots l
    , perasCertArrivalThreshold = PerasCertArrivalThreshold x
    , perasIgnoranceRounds = PerasIgnoranceRounds r
    , perasCooldownRounds = PerasCooldownRounds k
    , perasCertMaxRounds = PerasCertMaxRounds a
    , perasBootstrapStatus = maybe PerasBootstrapDisabled (PerasBootstrapEnabled . PerasRoundNo) boot
    }

toSummary :: Params -> Summary '[TestBlock]
toSummary Params{u, lMax} =
  neverForksSummary
    (EpochSize (u * 10))
    (slotLengthFromSec 1)
    (GenesisWindow 100)
    (PerasEnabled (PerasBlockMaxSlots lMax, PerasRoundLength u))

toBlocks :: [Word64] -> [TestBlock]
toBlocks [] = []
toBlocks (s : ss) = scanl next (firstBlock 0){tbSlot = SlotNo s} ss
 where
  next b s' = (successorBlock b){tbSlot = SlotNo s'}

toFragment :: VotingSetup -> AnchoredFragment (Header TestBlock)
toFragment VotingSetup{chain, immutable} =
  AF.fromOldestFirst anchor (getHeader <$> volatile)
 where
  (old, volatile) = splitAt immutable (toBlocks chain)
  anchor = maybe AF.AnchorGenesis (AF.anchorFromBlock . getHeader . NE.last) (NE.nonEmpty old)

toPoint :: [Word64] -> Target -> Point TestBlock
toPoint chain = \target -> case target of
  Genesis -> GenesisPoint
  OnChain i -> blockPoint (toBlocks chain !! i)
  OffChain s -> blockPoint (modifyFork (+ 1) (firstBlock 0)){tbSlot = SlotNo s}

toCert :: [Word64] -> Word64 -> Target -> ValidatedPerasCert TestBlock
toCert chain rnd target =
  ValidatedPerasCert
    { vpcCert =
        MockPerasCert
          { mockCertRound = PerasRoundNo rnd
          , mockCertBlock = toPoint chain target
          , mockCertVoters = NESet.singleton (unsafeIntToSeatIndex 0)
          }
    , vpcCertBoost = PerasWeight 1
    }

toWithOrigin :: Maybe Word64 -> WithOrigin PerasRoundNo
toWithOrigin = maybe Origin (NotOrigin . PerasRoundNo)

toVotingView ::
  VotingSetup ->
  Either
    PerasQryException
    (PerasVotingView (WithArrivalTime (ValidatedPerasCert TestBlock)) TestBlock)
toVotingView setup@VotingSetup{params, now, chain, seen, onChain} =
  runPerasQry (toSummary params) $
    mkPerasVotingView implParams rnd (maybe Origin NotOrigin latestSeen) (toWithOrigin onChain)
      =<< perasChainAtCandidateBlock (perasBlockMinSlots implParams) rnd (toFragment setup)
 where
  implParams = toParams params
  rnd = PerasRoundNo now
  latestSeen = arrived <$> seen
  -- In the middle of the slot
  arrived Cert{certRound, certTarget, certArrival} =
    WithArrivalTime
      (RelativeTime $ fromIntegral (certRound * u params + certArrival) + 0.5)
      (toCert chain certRound certTarget)

{-------------------------------------------------------------------------------
  Setups as states of the model
-------------------------------------------------------------------------------}

toSpecParams :: Params -> Spec.PerasParams
toSpecParams Params{u, l, lMax, x, r, k, a, boot} =
  Spec.defaultPerasParams
    { Spec.perasU = toInteger u
    , Spec.perasL = toInteger l
    , Spec.perasLmax = toInteger lMax
    , Spec.perasΔ = toInteger x
    , Spec.perasR = toInteger r
    , Spec.perasK = toInteger k
    , Spec.perasA = toInteger a
    , Spec.perasRboot = toInteger <$> boot
    }

specHash :: Target -> Spec.Hash Spec.Block
specHash = \target -> case target of
  Genesis -> Spec.genesisHash
  OnChain i -> Spec.MkHash . BS8.pack $ "block " <> show i
  OffChain s -> Spec.MkHash . BS8.pack $ "fork at " <> show s

specCert :: Word64 -> Target -> Spec.Certificate
specCert rnd target = Spec.MkCertificate (specRound rnd) (specHash target) 1

specRound :: Word64 -> Spec.RoundNumber
specRound = Spec.MkRoundNumber . toInteger

specSlot :: Word64 -> Spec.SlotNumber
specSlot = Spec.MkSlotNumber . toInteger

-- | The chain, with a certificate in its first block if there is one on chain
specChain :: [Word64] -> Maybe Word64 -> [Spec.Block]
specChain chain onChain = reverse $ zipWith block [0 ..] chain
 where
  block i s =
    Spec.MkBlock
      { Spec.slotNumber = specSlot s
      , Spec.creatorId = 1
      , Spec.parentBlock = if i == 0 then Spec.genesisHash else specHash (OnChain $ i - 1)
      , Spec.certificate = if i == 0 then flip specCert Genesis <$> onChain else Nothing
      , Spec.leadershipProof = Spec.MkLeadershipProof mempty
      , Spec.signature = Spec.MkSignature . Spec.hashBytes $ specHash (OnChain i)
      , Spec.bodyHash = Spec.MkHash mempty
      }

specVotingState :: VotingSetup -> Spec.NodeModel
specVotingState VotingSetup{params, now, chain, seen, onChain} =
  Spec.initialModelState
    { Spec.clock = specSlot (now * u params)
    , Spec.protocol = toSpecParams params
    , Spec.allChains = [specChain chain onChain]
    , Spec.allSeenCerts = maybe [] (pure . fst) certAndSlot
    , Spec.certSeenSlots = maybe [] pure certAndSlot
    }
 where
  certAndSlot = specSeen <$> seen
  specSeen Cert{certRound, certTarget, certArrival} =
    (specCert certRound certTarget, specSlot (certRound * u params + certArrival))

{-------------------------------------------------------------------------------
  Properties
-------------------------------------------------------------------------------}

holds :: Pred tag -> Bool
holds p = evalPred p isETrue
 where
  isETrue :: Evidence res tag -> Bool
  isETrue ETrue{} = True
  isETrue EFalse{} = False

prop_voting :: Property
prop_voting = forAllShrink genVotingSetup shrinkVotingSetup $ \setup@VotingSetup{chain, onChain} ->
  -- Without a block, the model has nowhere to put the certificate on chain.
  not (null chain && isJust onChain) ==>
    case toVotingView setup of
      Left err -> counterexample (show err) False
      Right view ->
        let state = specVotingState setup
            rule name impl spec = (name, holds impl, spec)
            rules =
              [ rule "VR-1A" (perasVR1A view) (Spec.vr1A state)
              , rule "VR-1B" (perasVR1B view) (Spec.vr1B state)
              , rule "VR-2A" (perasVR2A view) (Spec.vr2A state)
              , rule "VR-2B" (perasVR2B view) (Spec.vr2B state)
              , rule "VR-3" (perasVR3 view) (Spec.vr3 state)
              ]
            voteOf = case isPerasVotingAllowed view of
              Vote _ point -> Just point
              NoVote _ -> Nothing
            specVoteOf
              | Spec.checkVotingRules state = Just (Spec.votingBlockHash state)
              | otherwise = Nothing
            -- The model names blocks by their hash, see 'specHash'.
            pointOf h =
              lookup
                h
                [ (specHash t, toPoint chain t)
                | t <- Genesis : map OnChain [0 .. length chain - 1]
                ]
         in checkCoverage
              . cover 10 (isJust voteOf) "votes"
              . cover 10 (isNothing voteOf) "does not vote"
              . coverRules rules
              $ conjoin
                ( [ counterexample (name <> ": implementation " <> show i <> ", model " <> show m) (i == m)
                  | (name, i, m) <- rules
                  ]
                    ++ [ counterexample "vote" $
                           fmap Just voteOf === fmap pointOf specVoteOf
                       ]
                )
 where
  coverRules rules p = foldr coverRule p rules
  coverRule (name, i, _) = cover 5 i (name <> " holds") . cover 5 (not i) (name <> " fails")

-- | Smaller setups, that keep the assumptions of 'genVotingSetup'
shrinkVotingSetup :: VotingSetup -> [VotingSetup]
shrinkVotingSetup setup@VotingSetup{chain, immutable, seen, onChain, params} =
  [setup{immutable = 0} | immutable > 0]
    ++ [ setup{chain = init chain}
       | length chain > max 1 immutable
       , all (inside (length chain - 1)) seen
       ]
    ++ [setup{seen = Nothing} | isJust seen]
    ++ [setup{onChain = Nothing} | isJust onChain]
    ++ [setup{params = params{boot = Nothing}} | isJust (boot params)]
 where
  inside n Cert{certTarget} = case certTarget of
    OnChain i -> i < n
    _ -> True

data InclusionSetup = InclusionSetup
  { inclusionParams :: Params
  , inclusionRound :: Word64
  , certsSeen :: NE.NonEmpty Word64
  -- ^ The rounds of all certificates seen
  , latestOnChain :: Maybe Word64
  }
  deriving Show

genInclusionSetup :: Gen InclusionSetup
genInclusionSetup = do
  inclusionParams@Params{a} <- genParams
  inclusionRound <- choose (2, 14)
  let recent = frequency [(3, choose (0, inclusionRound)), (1, near a), (1, near 2)]
      near n = min inclusionRound <$> choose (back `monus` 1, back + 1)
       where
        back = inclusionRound `monus` n
  certsSeen <- (NE.:|) <$> recent <*> (flip vectorOf recent =<< choose (0, 4))
  latestOnChain <- frequency [(1, pure Nothing), (2, Just <$> recent)]
  pure InclusionSetup{inclusionParams, inclusionRound, certsSeen, latestOnChain}

prop_inclusion :: Property
prop_inclusion = forAll genInclusionSetup $
  \InclusionSetup{inclusionParams, inclusionRound, certsSeen, latestOnChain} ->
    let latest = maximum certsSeen
        view =
          mkPerasCertInclusionView
            (toParams inclusionParams)
            (PerasRoundNo inclusionRound)
            (toCert [] latest Genesis)
            (toWithOrigin latestOnChain)
            (Set.fromList (PerasRoundNo <$> NE.toList certsSeen))
        included = case needCert view of
          IncludeCert _ cert -> Just (unPerasRoundNo $ getPerasCertRound cert)
          DoNotIncludeCert _ -> Nothing
        state =
          Spec.initialModelState
            { Spec.clock = specSlot (inclusionRound * u inclusionParams)
            , Spec.protocol = toSpecParams inclusionParams
            , Spec.allChains = [specChain [1] latestOnChain]
            , Spec.allSeenCerts = [specCert c Genesis | c <- sort (NE.toList certsSeen)]
            }
        specIncluded = fromInteger . Spec.getRoundNumber . Spec.round <$> Spec.needCert' state
     in checkCoverage
          . cover 10 (isJust included) "includes a certificate"
          . cover 10 (isNothing included) "does not include a certificate"
          $ included === specIncluded

{-------------------------------------------------------------------------------
  Vote aggregation
-------------------------------------------------------------------------------}

data VotesSetup = VotesSetup
  { stakes :: [Integer]
  -- ^ The weight of each voter
  , quorum :: Integer
  -- ^ Including the safety margin
  , margin :: Integer
  , boost :: Word64
  , votes :: [TestVote]
  }
  deriving Show

data TestVote = TestVote
  { voter :: Int
  , voteRound :: Word64
  , voteTarget :: Target
  }
  deriving Show

genVotesSetup :: Gen VotesSetup
genVotesSetup = do
  stakes <- (flip vectorOf (choose (0, 4)) =<< choose (1, 6)) `suchThat` ((> 0) . sum)
  quorum <- choose (1, sum stakes + 1)
  margin <- choose (0, quorum)
  boost <- choose (1, 20)
  votes <- flip vectorOf (genVote $ length stakes) =<< choose (0, 25)
  pure VotesSetup{stakes, quorum, margin, boost, votes}
 where
  genVote n = TestVote <$> choose (0, n - 1) <*> choose (1, 2) <*> elements voteTargets

shrinkVotesSetup :: VotesSetup -> [VotesSetup]
shrinkVotesSetup setup@VotesSetup{votes} =
  [setup{votes = votes'} | votes' <- shrinkList (const []) votes]

voteTargets :: [Target]
voteTargets = [OnChain 0, OnChain 1, OffChain 1]

voteTargetPoint :: Target -> Point TestBlock
voteTargetPoint = toPoint [1, 2]

-- | What happens when a vote is added
data VoteOutcome
  = -- | There is a vote of this voter in this round
    Ignored
  | NoNewCert
  | -- | Round, block and boost of the certificate
    NewCert (Word64, Maybe Target, Word64)
  | -- | A second block reaches a quorum in the same round
    SecondQuorum
  deriving (Eq, Show)

-- | The voters, in the order of their seats
pools :: [PoolId]
pools = sort $ mkPoolId . show <$> [1 .. 6 :: Int]

-- | Add the votes to the vote database and to the model. Returns what happened for
-- each vote, and the certificates of each round at the end; for the implementation
-- first.
runVotes ::
  forall m.
  IOLike m =>
  VotesSetup ->
  m ([(VoteOutcome, VoteOutcome)], ([(Word64, Maybe Target, Word64)], [(Word64, Maybe Target, Word64)]))
runVotes VotesSetup{stakes, quorum, margin, boost, votes} = do
  db <-
    PerasVoteDB.createDB @m
      (PerasVoteDB.PerasVoteDbArgs nullTracer)
      (mockPerasEpochContextResolverHandle context)
  let step (outcomes, state) vote = do
        validated <- either (error . show) pure $ verifyPerasVote context (toVote vote)
        res <-
          try @_ @(PerasVoteDbError TestBlock) . join . atomically . PerasVoteDB.addVote db $
            WithArrivalTime (RelativeTime 0) validated
        outcome <- case res of
          Right PerasVoteAlreadyInDB -> pure Ignored
          Right AddedPerasVoteButDidntGenerateNewCert -> pure NoNewCert
          Right (AddedPerasVoteAndGeneratedNewCert cert) -> pure . NewCert $ fromCert cert
          Left MultipleWinnersInRound{} -> pure SecondQuorum
          Left err -> throwIO err
        let (specOutcome, state') = specStep state vote
        pure ((outcome, specOutcome) : outcomes, state')
  (outcomes, final) <- foldM step ([], initial) votes
  forged <- traverse (atomically . PerasVoteDB.getForgedCertForRound db . PerasRoundNo) [1, 2]
  pure
    ( reverse outcomes
    , ( [fromCert cert | Just cert <- forged]
      , sort' $ fromSpecCert <$> Spec.allSeenCerts final
      )
    )
 where
  total = sum stakes

  context :: PerasEpochContext TestBlock
  context =
    PerasEpochContext
      { pecCommittee =
          MockPerasVotingCommittee
            { weightDistr = Map.fromList $ zip pools [fromRational (w % total) | w <- stakes]
            }
      , pecParams =
          defaultPerasParams
            { perasWeight = PerasWeight boost
            , perasQuorumWeightThreshold =
                PerasQuorumWeightThreshold ((quorum - margin) % total)
            , perasQuorumWeightThresholdSafetyMargin =
                PerasQuorumWeightThresholdSafetyMargin (margin % total)
            }
      }

  toVote TestVote{voter, voteRound, voteTarget} =
    MockPerasVote
      { mockVoteRound = PerasRoundNo voteRound
      , mockVoteBlock = voteTargetPoint voteTarget
      , mockVoteSeatIndex = unsafeIntToSeatIndex voter
      }

  fromCert :: ValidatedPerasCert TestBlock -> (Word64, Maybe Target, Word64)
  fromCert cert =
    ( unPerasRoundNo $ getPerasCertRound cert
    , lookup (getPerasCertBlock cert) [(voteTargetPoint t, t) | t <- voteTargets]
    , unPerasWeight $ vpcCertBoost cert
    )

  initial =
    Spec.initialModelState
      { Spec.protocol =
          Spec.defaultPerasParams
            { Spec.perasτ = quorum
            , Spec.perasB = toInteger boost
            , Spec.perasWeights = zip [0 ..] stakes
            }
      }

  specStep state TestVote{voter, voteRound, voteTarget}
    | length (Spec.allVotes state') == length (Spec.allVotes state) = (Ignored, state)
    | otherwise = case Spec.allSeenCerts state' \\ Spec.allSeenCerts state of
        [] -> (NoNewCert, state')
        [cert]
          | Spec.round cert `notElem` (Spec.round <$> Spec.allSeenCerts state) ->
              (NewCert $ fromSpecCert cert, state')
        _ -> (SecondQuorum, state)
   where
    state' =
      Spec.addVote' state $
        Spec.MkVote
          (specRound voteRound)
          (toInteger voter)
          (Spec.MkMembershipProof mempty)
          (specHash voteTarget)
          (Spec.MkSignature mempty)

  fromSpecCert (Spec.MkCertificate rnd block weight) =
    ( fromInteger $ Spec.getRoundNumber rnd
    , lookup block [(specHash t, t) | t <- voteTargets]
    , fromIntegral weight
    )

  -- By round, there is at most one certificate for each
  sort' certs = [cert | rnd <- [1, 2], cert@(rnd', _, _) <- certs, rnd == rnd']

prop_votes :: Property
prop_votes = forAllShrink genVotesSetup shrinkVotesSetup $ \setup@VotesSetup{stakes, quorum, votes} ->
  let (outcomes, (forged, specForged)) = runSimOrThrow (runVotes setup)
      happened p = any (p . fst) outcomes
      isNewCert = \outcome -> case outcome of
        NewCert{} -> True
        _ -> False
      equivocates =
        or
          [ voter v == voter v' && voteRound v == voteRound v' && voteTarget v /= voteTarget v'
          | v <- votes
          , v' <- votes
          ]
   in checkCoverage
        . cover 30 (happened isNewCert) "certificate"
        . cover 5 (length forged == 2) "certificates in both rounds"
        . cover 30 equivocates "a voter votes for two blocks in a round"
        . cover 3 (happened (== SecondQuorum)) "two quorums in a round"
        $ conjoin
          [ counterexample "outcome of each vote" $ map fst outcomes === map snd outcomes
          , counterexample "certificates at the end" $ forged === specForged
          , -- Every voter has one vote per round, so this many votes do not exist (S1).
            counterexample "two quorums that do not fit into the total weight" $
              2 * quorum <= sum stakes || not (happened (== SecondQuorum))
          ]

{-------------------------------------------------------------------------------
  Chain selection
-------------------------------------------------------------------------------}

-- | Two chains with a common prefix
data ForkSetup = ForkSetup
  { common, ours, theirs :: [Word64]
  -- ^ The slots of the blocks, oldest first
  , anchorAt :: Int
  -- ^ How many blocks of the common prefix are not in the fragments
  , certBoost :: Word64
  , certs :: [(Word64, CertBlock)]
  -- ^ The certificates in the order in which they arrive. The same one can arrive
  -- several times.
  }
  deriving Show

-- | The block that a certificate is for, by its position
data CertBlock = Common Int | Ours Int | Theirs Int | Unknown
  deriving (Eq, Show)

genForkSetup :: Gen ForkSetup
genForkSetup = do
  common <- genSlots 0 =<< choose (0, 4)
  let forkSlot = if null common then 0 else last common
  ours <- genSlots forkSlot =<< choose (0, 5)
  theirs <- genSlots forkSlot =<< choose (0, 5)
  anchorAt <- choose (0, length common)
  certBoost <- choose (1, 4)
  let genBlock =
        frequency $
          [(1, pure Unknown)]
            ++ [ (weight, position <$> choose (0, length slots - 1))
               | (weight, position, slots) <-
                   [(1, Common, common), (3, Ours, ours), (3, Theirs, theirs)]
               , not (null slots)
               ]
  -- One certificate per round (S1)
  distinct <- zip [1 ..] <$> (flip vectorOf genBlock =<< choose (0, 5))
  repeated <- sublistOf distinct
  certs <- shuffle (distinct ++ repeated)
  pure ForkSetup{common, ours, theirs, anchorAt, certBoost, certs}
 where
  genSlots after n = tail . scanl (+) after <$> vectorOf n (choose (1, 3))

shrinkForkSetup :: ForkSetup -> [ForkSetup]
shrinkForkSetup setup@ForkSetup{anchorAt, certs} =
  [setup{certs = certs'} | certs' <- shrinkList (const []) certs]
    ++ [setup{anchorAt = 0} | anchorAt > 0]

prop_chains :: Property
prop_chains = forAllShrink genForkSetup shrinkForkSetup $
  \ForkSetup{common, ours, theirs, anchorAt, certBoost, certs} ->
    let commonBlocks = extend 0 Nothing common
        forkPoint = if null commonBlocks then Nothing else Just (last commonBlocks)
        ourBlocks = extend 0 forkPoint ours
        theirBlocks = extend 1 forkPoint theirs
        blockOf target = case target of
          Common i -> commonBlocks !! i
          Ours i -> ourBlocks !! i
          Theirs i -> theirBlocks !! i
          Unknown -> modifyFork (+ 2) (firstBlock 0)

        fragment blocks = AF.fromOldestFirst anchor (getHeader <$> drop anchorAt commonBlocks ++ blocks)
        anchor
          | anchorAt == 0 = AF.AnchorGenesis
          | otherwise = AF.anchorFromBlock (getHeader $ commonBlocks !! (anchorAt - 1))
        implOurs = fragment ourBlocks
        implTheirs = fragment theirBlocks
        (weights, latestSeen) = runSimOrThrow $ do
          db <- PerasCertDB.createDB (PerasCertDB.PerasCertDbArgs nullTracer)
          sequence_
            [ join . atomically . PerasCertDB.addCert db . WithArrivalTime (RelativeTime 0) $
                ValidatedPerasCert
                  { vpcCert =
                      MockPerasCert
                        { mockCertRound = PerasRoundNo rnd
                        , mockCertBlock = blockPoint (blockOf target)
                        , mockCertVoters = NESet.singleton (unsafeIntToSeatIndex 0)
                        }
                  , vpcCertBoost = PerasWeight certBoost
                  }
            | (rnd, target) <- certs
            ]
          atomically $
            (,)
              <$> (forgetFingerprint <$> PerasCertDB.getWeightSnapshot db)
              <*> (fmap getPerasCertRound <$> PerasCertDB.getLatestCertSeen db)
        cfg = topLevelConfigBlock singleNodeTestConfig
        order = compareAnchoredFragments cfg weights implOurs implTheirs
        switches = shouldSwitch $ preferAnchoredCandidate cfg weights implOurs implTheirs

        hashOf = Spec.MkHash . BS8.pack . show . blockHash
        specCerts =
          foldr
            Spec.insertCert
            []
            [ Spec.MkCertificate (specRound rnd) (hashOf $ blockOf target) (fromIntegral certBoost)
            | (rnd, target) <- reverse certs
            ]
        specOurs = toSpecChain (commonBlocks ++ ourBlocks)
        specTheirs = toSpecChain (commonBlocks ++ theirBlocks)
        toSpecChain blocks =
          reverse $
            zipWith specBlock (Spec.genesisHash : map hashOf blocks) blocks
        specBlock parent b =
          Spec.MkBlock
            { Spec.slotNumber = specSlot . unSlotNo $ tbSlot b
            , Spec.creatorId = 1
            , Spec.parentBlock = parent
            , Spec.certificate = Nothing
            , Spec.leadershipProof = Spec.MkLeadershipProof mempty
            , Spec.signature = Spec.MkSignature . Spec.hashBytes $ hashOf b
            , Spec.bodyHash = Spec.MkHash mempty
            }
        tie = Spec.chainWeight specCerts specOurs == Spec.chainWeight specCerts specTheirs
        specOrder
          | tie = EQ
          | otherwise = Spec.compareChains specCerts specOurs specTheirs
     in checkCoverage
          . cover 20 (order == LT) "their chain is better"
          . cover 20 (order == GT) "our chain is better"
          . cover 5 (tie && not (null certs)) "tie, with certificates"
          . cover 2 (switches && length theirs < length ours) "switches to a shorter chain"
          . cover 5 (length (nub certs) < length certs) "a certificate arrives twice"
          . cover 5 (switches && null ours) "extends our chain"
          $ conjoin
            [ counterexample "order of the chains" $ order === specOrder
            , counterexample "switches to their chain" $ switches === (specOrder == LT)
            , counterexample "latest certificate seen" $
                (toInteger . unPerasRoundNo <$> latestSeen)
                  === (Spec.getRoundNumber . Spec.round <$> Spec.latestCert specCerts)
            ]
 where
  extend _ _ [] = []
  extend fork parent (s : ss) = block : extend 0 (Just block) ss
   where
    block = (modifyFork (+ fork) $ maybe (firstBlock 0) successorBlock parent){tbSlot = SlotNo s}
