{-# LANGUAGE DataKinds #-}
{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE NamedFieldPuns #-}
{-# LANGUAGE TypeApplications #-}

-- | Which Peras certificates a block may contain.
--
-- The design document (section "Changes to the block body") requires for a block of
-- round @r@ with a certificate that
--
-- 1. the certificate is valid,
-- 2. its round is greater than that of the previous certificate on chain, and
-- 3. its round lies between @r - A@ and @r@.
--
-- All nodes have to agree on these rules, otherwise the chain could split.
module Test.Consensus.Peras.Cert.InBlock (tests) where

import Cardano.Ledger.BaseTypes (knownNonZeroBounded)
import Control.Monad.Except (runExcept)
import Data.Containers.NonEmpty (NE)
import Data.Foldable (foldlM)
import Data.Maybe.Strict (StrictMaybe (..))
import Data.Set (Set)
import qualified Data.Set.NonEmpty as NESet
import Data.Word (Word64)
import Ouroboros.Consensus.Block
import Ouroboros.Consensus.Block.SupportsPeras
import Ouroboros.Consensus.Config
import Ouroboros.Consensus.HardFork.History (EraParams (..))
import Ouroboros.Consensus.Ledger.Abstract
import Ouroboros.Consensus.Ledger.Extended
import Ouroboros.Consensus.Ledger.Peras (PerasState (..))
import Ouroboros.Consensus.Peras.Cert.Inclusion (PerasCertInBlockRoundError (..))
import Ouroboros.Consensus.Peras.Cert.Mock (MockPerasCert (..))
import Ouroboros.Consensus.Peras.Crypto.Mock (unsafeIntToSeatIndex)
import Ouroboros.Consensus.Storage.ImmutableDB.Chunks.Internal (ChunkSize (..))
import Test.Ouroboros.Storage.TestBlock
import Test.Tasty (TestTree, testGroup)
import Test.Tasty.HUnit

tests :: TestTree
tests =
  testGroup
    "Certificates in blocks"
    [ testGroup
        "accepted, as in the design"
        [ testCase "a certificate of a recent round" $
            [(500, Just (cert 498))] `leadsTo` SJust 498
        , testCase "a certificate of the round of the block" $
            [(500, Just (cert 500))] `leadsTo` SJust 500
        , testCase "a certificate that is about to expire" $
            [(500, Just (cert (500 - maxAge)))] `leadsTo` SJust (500 - maxAge)
        , testCase "a newer certificate than the one on chain" $
            [(500, Just (cert 498)), (510, Just (cert 499))] `leadsTo` SJust 499
        , testCase "no certificate" $
            [(500, Just (cert 498)), (510, Nothing)] `leadsTo` SJust 498
        ]
    , testGroup
        "rejected, as in the design"
        [ testCase "a certificate without a quorum" $
            [(500, Just (cert 498){mockCertVoters = seat 1})] `isRejectedWith` \case
              ExtValidationErrorPerasCertInBlock _ -> True
              _ -> False
        , testCase "an expired certificate" $
            [(500, Just (cert (500 - maxAge - 1)))]
              `isRejectedForRound` PerasCertInBlockExpired
                (PerasRoundNo (500 - maxAge - 1))
                (PerasRoundNo 500)
                (PerasCertMaxRounds maxAge)
        , testCase "the certificate that is already on chain" $
            [(500, Just (cert 498)), (510, Just (cert 498))]
              `isRejectedForRound` PerasCertInBlockNotNewerThanOnChain (PerasRoundNo 498) (PerasRoundNo 498)
        , testCase "an older certificate than the one on chain" $
            [(500, Just (cert 498)), (510, Just (cert 497))]
              `isRejectedForRound` PerasCertInBlockNotNewerThanOnChain (PerasRoundNo 497) (PerasRoundNo 498)
        , testCase "a certificate of a later round than the block" $
            [(500, Just (cert 501))]
              `isRejectedForRound` PerasCertInBlockFromLaterRound (PerasRoundNo 501) (PerasRoundNo 500)
        ]
    ]

{-------------------------------------------------------------------------------
  Assertions
-------------------------------------------------------------------------------}

-- | Blocks to apply in order, by their slot. A round is one slot long.
type Blocks = [(Word64, Maybe (PerasCert TestBlock))]

-- | The blocks are valid, and then this is the latest certificate on chain.
leadsTo :: HasCallStack => Blocks -> StrictMaybe Word64 -> Assertion
leadsTo blocks expected = applyBlocks blocks @?= Right (PerasRoundNo <$> expected)

isRejectedWith ::
  HasCallStack => Blocks -> (ExtValidationError TestBlock -> Bool) -> Assertion
isRejectedWith blocks expected = case applyBlocks blocks of
  Left err -> assertBool ("rejected for another reason: " <> show err) (expected err)
  Right latest -> assertFailure $ "accepted, latest certificate on chain: " <> show latest

isRejectedForRound :: HasCallStack => Blocks -> PerasCertInBlockRoundError -> Assertion
isRejectedForRound blocks expected =
  applyBlocks blocks @?= Left (ExtValidationErrorPerasCertInBlockRound expected)

{-------------------------------------------------------------------------------
  Applying blocks
-------------------------------------------------------------------------------}

-- | @A@, the maximum age of a certificate in rounds
maxAge :: Word64
maxAge = unPerasCertMaxRounds $ perasCertMaxRounds (defaultPerasParams @TestBlock)

-- | A certificate of a round, for the genesis block
cert :: Word64 -> PerasCert TestBlock
cert rnd =
  MockPerasCert
    { mockCertRound = PerasRoundNo rnd
    , mockCertBlock = GenesisPoint
    , mockCertVoters = seat 0
    }

-- | Seat 0 has all the stake, there are no others.
seat :: Int -> NE (Set PerasSeatIndex)
seat = NESet.singleton . unsafeIntToSeatIndex

-- | The round of the latest certificate on chain after applying these blocks
applyBlocks :: Blocks -> Either (ExtValidationError TestBlock) (StrictMaybe PerasRoundNo)
applyBlocks blocks =
  fmap (latestPerasCertOnChainRound . perasState) $
    runExcept (foldlM apply (testInitExtLedger ledgerConfig) (toChain blocks))
 where
  apply st blk =
    convertMapKind <$> tickThenApply OmitLedgerEvents (ExtLedgerCfg config) blk (convertMapKind st)

toChain :: Blocks -> [TestBlock]
toChain [] = []
toChain ((slot0, cert0) : rest) =
  scanl (\blk (slot, c) -> mkNextBlock blk (SlotNo slot) (body c)) (firstBlock (SlotNo slot0) (body cert0)) rest
 where
  body tbPerasCert = TestBody{tbForkNo = 0, tbIsValid = True, tbPerasCert}

config :: TopLevelConfig TestBlock
config =
  (mkTestConfig (SecurityParam (knownNonZeroBounded @10)) (ChunkSize False 10))
    { topLevelConfigLedger = ledgerConfig
    }

-- | Rounds of one slot, and an epoch that is long enough for certificates to expire
-- in it. Otherwise their round could not be resolved, which is another error.
ledgerConfig :: LedgerConfig TestBlock
ledgerConfig =
  (topLevelConfigLedger (mkTestConfig (SecurityParam (knownNonZeroBounded @10)) (ChunkSize False 10)))
    { eraEpochSize = EpochSize 1000
    , eraPerasParams = PerasEnabled (PerasBlockMaxSlots 100, PerasRoundLength 1)
    }
