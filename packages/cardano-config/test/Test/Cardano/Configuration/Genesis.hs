{-# LANGUAGE TypeApplications #-}

-- | Tests for the genesis files a configuration names: reading, decoding and
-- hash-checking them, the errors when that fails, the gating of the
-- experimental (Dijkstra) genesis, and 'refreshGenesisHashes'.
module Test.Cardano.Configuration.Genesis (tests) where

import Cardano.Configuration (resolveConfiguration)
import qualified Cardano.Configuration as C
import Cardano.Configuration.Edit
  ( configurationDocumentFromValue
  , readConfigurationDocument
  , refreshGenesisHashes
  , writeConfigurationDocument
  )
import Cardano.Configuration.File
import Cardano.Configuration.Genesis (GenesisReadError (..), genesisFileHash, readGenesisFile)
import Cardano.Configuration.Genesis.Byron (readByronGenesisConfig)
import Cardano.Crypto.Hash (Blake2b_256, Hash, hashFromTextAsHex, hashToTextAsHex)
import Cardano.Crypto.ProtocolMagic (RequiresNetworkMagic (RequiresNoMagic))
import Cardano.Ledger.Alonzo.Genesis (AlonzoGenesis)
import Cardano.Ledger.BaseTypes (StrictMaybe (..), isSJust)
import Cardano.Ledger.Conway.Genesis (ConwayGenesis)
import Cardano.Ledger.Dijkstra.Genesis (DijkstraGenesis)
import Cardano.Ledger.Shelley.Genesis (ShelleyGenesis)
import Control.Exception (IOException, SomeException, displayException, evaluate, try)
import Data.Aeson (Value (..), encodeFile)
import qualified Data.Aeson.Key as K
import qualified Data.Aeson.KeyMap as KM
import Data.Aeson.Types (JSONPathElement (Key))
import Data.List (isInfixOf, stripPrefix)
import Data.Maybe (fromJust, fromMaybe)
import qualified Data.Text as T
import System.Directory (copyFile, removeFile)
import System.FilePath ((</>))
import System.IO.Temp (withSystemTempDirectory)
import Test.Cardano.Configuration.Fixtures (cliArgs, decodeData, expectOk, getDataFileName)
import Test.Tasty (TestTree, testGroup)
import Test.Tasty.HUnit (Assertion, assertBool, assertFailure, testCase)

-- | The genesis cases.
tests :: TestTree
tests =
  testGroup
    "genesis"
    [ dijkstraGenesisDecodeCase
    , dijkstraGenesisHashMismatchCase
    , genesisHashRequiredCase
    , genesisHashPresentCase
    , experimentalGenesisGateCase
    , experimentalGenesisRequiredCase
    , decodeCase
        "test/examples/mainnet-shelley-genesis.json (decodes via the ledger instances)"
        (decodeData "test/examples/mainnet-shelley-genesis.json" :: IO (Either String ShelleyGenesis))
    , decodeCase
        "test/examples/mainnet-alonzo-genesis.json (decodes via the ledger instances)"
        (decodeData "test/examples/mainnet-alonzo-genesis.json" :: IO (Either String AlonzoGenesis))
    , decodeCase
        "test/examples/mainnet-conway-genesis.json (decodes via the ledger instances)"
        (decodeData "test/examples/mainnet-conway-genesis.json" :: IO (Either String ConwayGenesis))
    , byronGenesisDecodeCase
    , genesisHashMismatchMessageCase
    , genesisMissingFileMessageCase
    , genesisUndecodableFileMessageCase
    , refreshMissingHashesCase
    , refreshStaleHashesCase
    , refreshMissingFileCase
    ]

-- | Decode a single example via its 'FromJSON' instance, forcing the result.
decodeCase :: Show a => String -> IO (Either String a) -> TestTree
decodeCase label act =
  testCase label $ do
    res <- act
    case res of
      Left err -> assertFailure err
      Right v -> () <$ evaluate (length (show v))

dijkstraGenesisDecodeCase :: TestTree
dijkstraGenesisDecodeCase =
  testCase "test/examples/dijkstra-genesis.json (decodes via the ledger instance)" $ do
    path <- getDataFileName "test/examples/dijkstra-genesis.json"
    res <-
      readGenesisFile @DijkstraGenesis
        ( fromJust $
            hashFromTextAsHex (T.pack "d939e640f5aece1b33b15345b7ae095aa2d8f93f703292e8ec1564c6b02d5f30")
        )
        path
    case res of
      Left err -> assertFailure (show err)
      Right g -> () <$ evaluate (length (show g))

-- | Reading a genesis file with a wrong expected hash is rejected.
dijkstraGenesisHashMismatchCase :: TestTree
dijkstraGenesisHashMismatchCase =
  testCase "test/examples/dijkstra-genesis.json (wrong hash is rejected)" $ do
    path <- getDataFileName "test/examples/dijkstra-genesis.json"
    let wrongHash :: Hash Blake2b_256 a
        wrongHash = fromJust $ hashFromTextAsHex (T.pack (replicate 64 '0'))
    res <- readGenesisFile @DijkstraGenesis wrongHash path
    expectOk $ case res of
      Left (GenesisHashMismatch{}) -> Nothing
      Left err -> Just ("expected a hash mismatch, got: " <> show err)
      Right _ -> Just "expected a hash mismatch, but the read succeeded"

-- | A @DijkstraGenesisFile@ without a @DijkstraGenesisHash@ is rejected at parse
-- time: a genesis file must come with a pinned hash.
genesisHashRequiredCase :: TestTree
genesisHashRequiredCase =
  testCase "test/examples/testing-dijkstra-nohash.json (genesis file requires a hash)" $ do
    res <-
      decodeData "test/examples/testing-dijkstra-nohash.json" ::
        IO (Either String (TestingConfiguration StrictMaybe))
    expectOk $ case res of
      Left err
        | "DijkstraGenesisHash" `isInfixOf` err -> Nothing
        | otherwise -> Just ("rejected, but with an unexpected error: " <> err)
      Right _ -> Just "expected rejection (missing DijkstraGenesisHash), but decoding succeeded"

-- | A @DijkstraGenesisFile@ accompanied by a @DijkstraGenesisHash@ decodes.
genesisHashPresentCase :: TestTree
genesisHashPresentCase =
  decodeCase
    "test/examples/testing-dijkstra.json (genesis file + hash decodes)"
    ( decodeData "test/examples/testing-dijkstra.json" ::
        IO (Either String (TestingConfiguration StrictMaybe))
    )

-- | The experimental (Dijkstra) genesis is gated on the
-- @ExperimentalHardForksEnabled@ testing flag, as it is in @cardano-node@: with
-- the flag off the named @DijkstraGenesisFile@ is ignored outright and
-- 'experimentalGenesisConfig' is 'SNothing' on both the parse result and the
-- resolved configuration; with the flag on it is read, hash-checked and decoded
-- into an 'SJust'.
--
-- The gated-off fixture pins a deliberately wrong @DijkstraGenesisHash@, so
-- parsing it at all proves the file is not merely dropped after being read: it
-- is never opened.
--
-- Neither case says anything about it. A @DijkstraGenesisFile@ named while the
-- flag is off is passed over in silence, deliberately: turning the flag on
-- hard-forks the node onto an experimental era, which is coordinated across a
-- network, so no warning should read as a nudge towards it. This pins that
-- parsing is silent in both cases.
experimentalGenesisGateCase :: TestTree
experimentalGenesisGateCase =
  testCase "the Dijkstra genesis is gated on ExperimentalHardForksEnabled" $ do
    (off, offWarnings) <- getDataFileName gatedOff >>= parseConfigurationFiles
    (on, onWarnings) <- getDataFileName gatedOn >>= parseConfigurationFiles
    -- Nothing may mention the ignored file, by name or otherwise.
    let mentions ws = [w | w <- map renderConfigWarning ws, "ijkstra" `isInfixOf` w]
    case cliArgs [] of
      Nothing -> assertFailure "could not build default CLI arguments"
      Just cli -> do
        offResolved <- resolved cli off
        onResolved <- resolved cli on
        expectOk $
          case (experimentalGenesisConfig off, experimentalGenesisConfig on) of
            (SNothing, SJust _)
              | SNothing <- C.experimentalGenesisConfig offResolved
              , SJust _ <- C.experimentalGenesisConfig onResolved
              , null (mentions offWarnings)
              , null (mentions onWarnings) ->
                  Nothing
            _ ->
              Just $
                "unexpected gating: off="
                  <> show (isSJust (experimentalGenesisConfig off))
                  <> " offResolved="
                  <> show (isSJust (C.experimentalGenesisConfig offResolved))
                  <> " on="
                  <> show (isSJust (experimentalGenesisConfig on))
                  <> " onResolved="
                  <> show (isSJust (C.experimentalGenesisConfig onResolved))
                  <> " offMentions="
                  <> show (mentions offWarnings)
                  <> " onMentions="
                  <> show (mentions onWarnings)
 where
  gatedOff = "test/examples/dijkstra-gated-off.json"
  gatedOn = "test/examples/dijkstra-gated-on.json"
  resolved cli cfg =
    either (assertFailure . show) (pure . fst) (resolveConfiguration cli cfg)

-- | The other half of the gating: @ExperimentalHardForksEnabled: true@ without a
-- @DijkstraGenesisFile@ is rejected outright, as it is by @cardano-node@ (which
-- makes the genesis file a mandatory key of the block it parses only when the
-- flag is on). Enabling an era with no genesis to run it from is not a
-- configuration anyone meant to write.
--
-- The rejection is a resolution error, not a parse error, because
-- 'finalizeTesting' is where both keys are in hand; parsing the file on its own
-- still succeeds. The message is asserted on, not merely the failure: someone who
-- turned the flag on has to be able to fix their file from it, so it names both
-- keys.
experimentalGenesisRequiredCase :: TestTree
experimentalGenesisRequiredCase =
  testCase "ExperimentalHardForksEnabled without a DijkstraGenesisFile is rejected" $ do
    (cfg, _) <- getDataFileName fixture >>= parseConfigurationFiles
    expectOk $ case cliArgs [] of
      Nothing -> Just "could not build default CLI arguments"
      Just cli -> case resolveConfiguration cli cfg of
        Right _ -> Just "expected the configuration to be rejected, but it resolved"
        Left err
          | all (`isInfixOf` show err) named -> Nothing
          | otherwise -> Just ("rejected, but with an unexpected message: " <> show err)
 where
  fixture = "test/examples/dijkstra-gated-on-nofile.json"
  -- The message has to name the flag, the key to add and its hash key.
  named = ["ExperimentalHardForksEnabled", "DijkstraGenesisFile", "DijkstraGenesisHash"]

-- | The Byron genesis decodes (canonical JSON) and its hash checks out via the
-- ledger's reader. The expected hash is the real mainnet Byron genesis hash.
byronGenesisDecodeCase :: TestTree
byronGenesisDecodeCase =
  testCase "test/examples/mainnet-byron-genesis.json (decodes + hash-checks via the ledger)" $ do
    path <- getDataFileName "test/examples/mainnet-byron-genesis.json"
    case hashFromTextAsHex (T.pack "5f20df933584822601f9e3f8c024eb5eb252fe8cefb24d1317dc3d432e940ebb") of
      Nothing -> assertFailure "could not parse the expected Byron genesis hash"
      Just expected -> do
        res <- readByronGenesisConfig RequiresNoMagic expected path
        expectOk (either (Just . ("Byron read failed: " <>)) (const Nothing) res)

-- | A configuration whose hash for one genesis file is wrong is rejected with an
-- error that names the file and its key, and gives both hashes in words. The
-- Byron ledger checks the Byron genesis and this library checks the others, so
-- each era is tried in turn, with the other hashes right.
genesisHashMismatchMessageCase :: TestTree
genesisHashMismatchMessageCase =
  testCase "a wrong genesis hash is reported with both hashes" $
    withEditFixtures $ \dir -> do
      let file = dir </> "config.json"
          wrong = replicate 64 '0'
      mapM_
        ( \(fileKey, hashKey, genesisFile, genesisHash) -> do
            encodeFile file . editConfiguration $
              [ (key, if key == hashKey then wrong else hash)
              | (_, key, _, hash) <- genesisHashes
              ]
            result <- try @ConfigurationParsingError (parseConfigurationFiles file)
            expectOk $ case result of
              Left err
                | errFile err == SJust (dir </> genesisFile)
                , errPath err == [Key (K.fromString fileKey)]
                , errMessage err
                    == "the file's hash is " <> genesisHash <> ", but the configuration gives " <> wrong ->
                    Nothing
                | otherwise -> Just (hashKey <> ": unexpected error: " <> show err)
              Right _ -> Just (hashKey <> ": the wrong hash was accepted")
        )
        genesisHashes

-- | The key naming each genesis file, the key of its hash, the file and its hash.
genesisHashes :: [(String, String, FilePath, String)]
genesisHashes =
  [
    ( "ByronGenesisFile"
    , "ByronGenesisHash"
    , "mainnet-byron-genesis.json"
    , "5f20df933584822601f9e3f8c024eb5eb252fe8cefb24d1317dc3d432e940ebb"
    )
  ,
    ( "ShelleyGenesisFile"
    , "ShelleyGenesisHash"
    , "mainnet-shelley-genesis.json"
    , "1a3be38bcbb7911969283716ad7aa550250226b76a61fc51cc9a9a35d9276d81"
    )
  ,
    ( "AlonzoGenesisFile"
    , "AlonzoGenesisHash"
    , "mainnet-alonzo-genesis.json"
    , "7e94a15f55d1e82d10f09203fa1d40f8eede58fd8066542cf6566008068ed874"
    )
  ,
    ( "ConwayGenesisFile"
    , "ConwayGenesisHash"
    , "mainnet-conway-genesis.json"
    , "15a199f895e461ec0ffc6dd4e4028af28a492ab4e806d39cb674c88f7643ef62"
    )
  ,
    ( "DijkstraGenesisFile"
    , "DijkstraGenesisHash"
    , "dijkstra-genesis.json"
    , "d939e640f5aece1b33b15345b7ae095aa2d8f93f703292e8ec1564c6b02d5f30"
    )
  ]

-- | A configuration naming a genesis file that does not exist is rejected with
-- an error that names the file and its key, and gives the system's message
-- without the file. Each era is tried in turn.
genesisMissingFileMessageCase :: TestTree
genesisMissingFileMessageCase =
  testCase "a missing genesis file is reported in words" $
    mapM_
      ( \(fileKey, _, genesisFile, _) ->
          withEditFixtures $ \dir -> do
            let path = dir </> genesisFile
            removeFile path
            e <- readException path
            expectGenesisError dir fileKey genesisFile [] $ \message ->
              Just message == readErrorMessage path e
      )
      genesisHashes

-- | A configuration naming a genesis file that does not decode, with that
-- file's hash, is rejected with an error that names the file and its key, and
-- gives the decoder's message on one line. Each era is tried in turn. The Byron
-- ledger decodes the Byron genesis before it checks the hash, so a Byron file
-- that is JSON but not a genesis is tried too.
genesisUndecodableFileMessageCase :: TestTree
genesisUndecodableFileMessageCase =
  testCase "a genesis file that does not decode is reported in words" $
    mapM_
      ( \(fileKey, hashKey, genesisFile, _) ->
          withEditFixtures $ \dir -> do
            let path = dir </> genesisFile
                decodeError detail = (== "could not decode the file: " <> detail)
            writeFile path "not JSON"
            if fileKey == "ByronGenesisFile"
              then do
                expectGenesisError dir fileKey genesisFile [] $
                  decodeError "(line 1, column 1): unexpected \"o\" expecting \"null\""
                writeFile path "{}"
                expectGenesisError dir fileKey genesisFile [] $
                  decodeError "expected field protocolConsts"
              else do
                hash <- genesisFileHash path >>= either (assertFailure . show) pure
                decoded <- readGenesisFile @Value hash path
                case decoded of
                  Left (GenesisDecodeError _ decoderMessage) ->
                    expectGenesisError
                      dir
                      fileKey
                      genesisFile
                      [(hashKey, T.unpack (hashToTextAsHex hash))]
                      (== "could not decode the file: " <> decoderMessage)
                  _ -> assertFailure (path <> " did not fail to decode")
      )
      genesisHashes

-- | Parsing a configuration that names the genesis files in the directory, with
-- the mainnet hashes but for the given ones, fails on the given genesis file
-- with a message that passes the check.
expectGenesisError ::
  FilePath -> String -> FilePath -> [(String, String)] -> (String -> Bool) -> Assertion
expectGenesisError dir fileKey genesisFile hashes check = do
  let file = dir </> "config.json"
  encodeFile file . editConfiguration $
    [ (key, fromMaybe hash (lookup key hashes))
    | (_, key, _, hash) <- genesisHashes
    ]
  result <- try @ConfigurationParsingError (parseConfigurationFiles file)
  expectOk $ case result of
    Left err
      | errFile err == SJust (dir </> genesisFile)
      , errPath err == [Key (K.fromString fileKey)]
      , check (errMessage err) ->
          Nothing
      | otherwise -> Just (fileKey <> ": unexpected error: " <> show err)
    Right _ -> Just (fileKey <> ": the configuration was accepted")

-- | The exception that reading a missing file throws.
readException :: FilePath -> IO IOException
readException path =
  genesisFileHash path >>= \case
    Left (GenesisFileReadError _ e) -> pure e
    _ -> assertFailure (path <> " was read")

-- | The system's message for a file that cannot be read, without the file it
-- starts with.
readErrorMessage :: FilePath -> IOException -> Maybe String
readErrorMessage path e = stripPrefix (path <> ": ") (displayException e)

-- | A configuration written without genesis hashes reads as a document, and
-- once its hashes are filled in it parses with every genesis file checked.
refreshMissingHashesCase :: TestTree
refreshMissingHashesCase =
  testCase "refreshGenesisHashes fills in the genesis hashes a configuration leaves out" $
    withEditFixtures $ \dir -> do
      (document, _) <- configurationDocumentFromValue (editConfiguration [])
      refreshed <- refreshGenesisHashes dir document
      writeConfigurationDocument (dir </> "config.json") refreshed
      expectEditHashes (dir </> "config.json")

-- | A configuration whose genesis hashes are out of date is rejected when
-- parsed, still reads as a document, and parses once its hashes are refreshed.
refreshStaleHashesCase :: TestTree
refreshStaleHashesCase =
  testCase "refreshGenesisHashes replaces genesis hashes that are out of date" $
    withEditFixtures $ \dir -> do
      let file = dir </> "config.json"
          stale = replicate 64 '0'
      encodeFile file . editConfiguration $
        [ (key, stale)
        | key <-
            [ "ByronGenesisHash"
            , "ShelleyGenesisHash"
            , "AlonzoGenesisHash"
            , "ConwayGenesisHash"
            , "DijkstraGenesisHash"
            ]
        ]
      rejected <- try @SomeException (parseConfigurationFiles file)
      assertBool "the out-of-date hashes are rejected" (either (const True) (const False) rejected)
      (document, _) <- readConfigurationDocument file
      refreshGenesisHashes dir document >>= writeConfigurationDocument file
      expectEditHashes file

-- | A genesis file that does not exist is reported by 'refreshGenesisHashes' as
-- 'parseConfigurationFiles' reports it: with the system's message without the
-- file. Each era is tried in turn.
refreshMissingFileCase :: TestTree
refreshMissingFileCase =
  testCase "refreshGenesisHashes reports a missing genesis file in words" $
    mapM_
      ( \(fileKey, _, genesisFile, _) ->
          withEditFixtures $ \dir -> do
            let path = dir </> genesisFile
            removeFile path
            e <- readException path
            (document, _) <- configurationDocumentFromValue (editConfiguration [])
            result <- try @ConfigurationParsingError (refreshGenesisHashes dir document)
            expectOk $ case result of
              Left err
                | errFile err == SJust path
                , errPath err == [Key (K.fromString fileKey)]
                , Just (errMessage err) == readErrorMessage path e ->
                    Nothing
                | otherwise -> Just (fileKey <> ": unexpected error: " <> show err)
              Right _ -> Just (fileKey <> ": the missing file was not reported")
      )
      genesisHashes

-- | Run an edit case in a fresh directory holding the genesis files
-- 'editConfiguration' names.
withEditFixtures :: (FilePath -> IO a) -> IO a
withEditFixtures k =
  withSystemTempDirectory "cardano-config-edit" $ \dir -> do
    mapM_
      ( \file -> do
          source <- getDataFileName ("test/examples" </> file)
          copyFile source (dir </> file)
      )
      [ "mainnet-byron-genesis.json"
      , "mainnet-shelley-genesis.json"
      , "mainnet-alonzo-genesis.json"
      , "mainnet-conway-genesis.json"
      , "dijkstra-genesis.json"
      ]
    k dir

-- | A flat configuration naming the mainnet genesis files and the Dijkstra one,
-- with the given extra keys (hashes).
editConfiguration :: [(String, String)] -> Value
editConfiguration extra =
  Object . KM.fromList $
    [ (K.fromString k, String (T.pack v))
    | (k, v) <-
        [ ("ByronGenesisFile", "mainnet-byron-genesis.json")
        , ("ShelleyGenesisFile", "mainnet-shelley-genesis.json")
        , ("AlonzoGenesisFile", "mainnet-alonzo-genesis.json")
        , ("ConwayGenesisFile", "mainnet-conway-genesis.json")
        , ("DijkstraGenesisFile", "dijkstra-genesis.json")
        ]
          <> extra
    ]
      <> [(K.fromString "ExperimentalHardForksEnabled", Bool True)]

-- | The configuration parses, with every genesis file read and checked, and its
-- genesis hashes are the mainnet ones.
expectEditHashes :: FilePath -> Assertion
expectEditHashes file = do
  (config, _) <- parseConfigurationFiles file
  let protocol = protocolConfiguration config
      hashText = T.unpack . hashToTextAsHex
  assertBool "the Dijkstra genesis is read" (isSJust (experimentalGenesisConfig config))
  mapM_
    ( \(era, actual, expected) ->
        assertBool (era <> " genesis hash: " <> actual) (actual == expected)
    )
    [
      ( "Byron"
      , hashText (C.hash (C.byronGenesisFile (byronGenesis protocol)))
      , "5f20df933584822601f9e3f8c024eb5eb252fe8cefb24d1317dc3d432e940ebb"
      )
    ,
      ( "Shelley"
      , hashText (C.hash (shelleyGenesis protocol))
      , "1a3be38bcbb7911969283716ad7aa550250226b76a61fc51cc9a9a35d9276d81"
      )
    ,
      ( "Alonzo"
      , hashText (C.hash (alonzoGenesis protocol))
      , "7e94a15f55d1e82d10f09203fa1d40f8eede58fd8066542cf6566008068ed874"
      )
    ,
      ( "Conway"
      , hashText (C.hash (conwayGenesis protocol))
      , "15a199f895e461ec0ffc6dd4e4028af28a492ab4e806d39cb674c88f7643ef62"
      )
    ]
