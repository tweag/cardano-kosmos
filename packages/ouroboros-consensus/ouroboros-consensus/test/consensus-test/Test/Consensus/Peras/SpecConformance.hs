{-# LANGUAGE DataKinds #-}
{-# LANGUAGE NamedFieldPuns #-}
{-# LANGUAGE RankNTypes #-}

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
module Test.Consensus.Peras.SpecConformance (tests) where

import Data.Bifunctor (first)
import qualified Data.ByteString.Char8 as BS8
import Data.Containers.NonEmpty (HasNonEmpty (..))
import Data.List (sort)
import qualified Data.List.NonEmpty as NE
import Data.Maybe (isJust, isNothing)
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
import Ouroboros.Consensus.HardFork.History (Summary, neverForksSummary)
import Ouroboros.Consensus.Peras.Cert.Inclusion
  ( PerasCertInclusionRulesDecision (..)
  , mkPerasCertInclusionView
  , needCert
  )
import Ouroboros.Consensus.Peras.Cert.Mock (MockPerasCert (..))
import Ouroboros.Consensus.Peras.Crypto.Mock (unsafeIntToSeatIndex)
import Ouroboros.Consensus.Peras.Voting.Rules
import Ouroboros.Consensus.Peras.Voting.View
import Ouroboros.Consensus.Util.Pred (Evidence (..), Pred, evalPred)
import Ouroboros.Network.AnchoredFragment (AnchoredFragment)
import qualified Ouroboros.Network.AnchoredFragment as AF
import qualified Test.Consensus.Peras.Spec.Block as Spec
import qualified Test.Consensus.Peras.Spec.Crypto as Spec
import qualified Test.Consensus.Peras.Spec.Model as Spec
import qualified Test.Consensus.Peras.Spec.Numbering as Spec
import qualified Test.Consensus.Peras.Spec.Params as Spec
import Test.Tasty (TestTree, testGroup)
import Test.Tasty.QuickCheck
import Test.Util.TestBlock (TestBlock, firstBlock, modifyFork, successorBlock, tbSlot)
import Test.Util.TestEnv (adjustQuickCheckTests)

tests :: TestTree
tests =
  adjustQuickCheckTests (* 1000) $
    testGroup
      "Conformance to the specification"
      [ testProperty "voting" prop_voting
      , testProperty "certificate inclusion" prop_inclusion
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
