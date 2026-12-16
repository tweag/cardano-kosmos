{-# LANGUAGE TemplateHaskell #-}

-- | Finding and decoding the fixture files under @test/examples/@ and
-- @schemas/@, parsing command-line arguments, and failing a case with the
-- problem it found. The test modules share these.
module Test.Cardano.Configuration.Fixtures
  ( getDataFileName
  , expectOk
  , decodeData
  , cliArgs
  ) where

import Cardano.Configuration.CliArgs (CliArgs, parseCliArgs)
import Data.Aeson (FromJSON, eitherDecodeFileStrict')
import Data.FileEmbed (makeRelativeToProject)
import Language.Haskell.TH.Syntax (lift)
import Options.Applicative (defaultPrefs, execParserPure, getParseResult, info)
import System.Directory (doesFileExist)
import System.FilePath ((</>))
import Test.Tasty.HUnit (Assertion, assertFailure)

-- | The package directory (the one holding the @.cabal@ file), resolved at
-- compile time by @file-embed@. The fixtures live under it.
packageRoot :: FilePath
packageRoot = $(makeRelativeToProject "." >>= lift)

-- | Resolve a fixture path relative to the package root. This replaces the
-- @Paths_cardano_config@ function of the same name, which resolved the same
-- files through the Cabal data directory the package no longer installs.
--
-- The baked-in root can be gone by the time the tests run: @haskell.nix@
-- builds the suite in one derivation and runs it in another, and on Darwin each
-- gets its own randomly named build directory. The run then happens in the
-- unpacked source tree, so the path is resolved against the working directory
-- instead.
getDataFileName :: FilePath -> IO FilePath
getDataFileName p = do
  baked <- doesFileExist (packageRoot </> "cardano-config.cabal")
  pure (if baked then packageRoot </> p else p)

-- | Fail the assertion with the message when one is present, otherwise pass.
expectOk :: Maybe String -> Assertion
expectOk = maybe (pure ()) assertFailure

-- | Decode a packaged data file (resolved via 'getDataFileName') through its
-- 'FromJSON' instance.
decodeData :: FromJSON a => FilePath -> IO (Either String a)
decodeData p = getDataFileName p >>= eitherDecodeFileStrict'

cliArgs :: [String] -> Maybe CliArgs
cliArgs = getParseResult . execParserPure defaultPrefs (info parseCliArgs mempty)
