---- MODULE S2_restart_G5 ----
EXTENDS Sequences, TLCExt, Toolbox, Peras, Naturals, TLC

_expression ==
    LET Peras_TEExpression == INSTANCE Peras_TEExpression
    IN Peras_TEExpression!expression
----

_trace ==
    LET Peras_TETrace == INSTANCE Peras_TETrace
    IN Peras_TETrace!trace
----

_inv ==
    ~(
        TLCGet("level") = Len(_TETrace)
        /\
        blockInfo = (<<[slot |-> 3, parent |-> 0, creator |-> 1, cert |-> [round |-> -1, block |-> 0]], [slot |-> 7, parent |-> 1, creator |-> 2, cert |-> [round |-> -1, block |-> 0]]>>)
        /\
        seenVotes = (<<{[round |-> 5, block |-> 2, voter |-> 1]}, {}, {[round |-> 5, block |-> 1, voter |-> 1], [round |-> 5, block |-> 1, voter |-> 3]}>>)
        /\
        formedCerts = ({})
        /\
        seenCerts = (<<{}, {}, {}>>)
        /\
        slot = (10)
        /\
        nextBlock = (3)
        /\
        latestSeen = (<<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>)
        /\
        latestSeenAt = (<<0, 0, 0>>)
        /\
        known = (<<{1, 2}, {1, 2}, {1}>>)
        /\
        castHistory = (<<{[round |-> 5, block |-> 1, ok |-> TRUE], [round |-> 5, block |-> 2, ok |-> TRUE]}, {[round |-> 5, block |-> 2, ok |-> TRUE]}, {[round |-> 5, block |-> 1, ok |-> TRUE]}>>)
        /\
        everLatestAt = (<<0, 0, 0>>)
        /\
        crashed = (<<FALSE, TRUE, FALSE>>)
        /\
        everLatest = (<<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>)
        /\
        chan = (<<<<<<>>, <<[type |-> "vote", body |-> [round |-> 5, block |-> 2, voter |-> 1]]>>, <<[type |-> "vote", body |-> [round |-> 5, block |-> 2, voter |-> 1]]>>>>, <<<<>>, <<>>, <<[type |-> "block", body |-> 2], [type |-> "vote", body |-> [round |-> 5, block |-> 2, voter |-> 2]]>>>>, <<<<[type |-> "vote", body |-> [round |-> 5, block |-> 1, voter |-> 3]]>>, <<[type |-> "vote", body |-> [round |-> 5, block |-> 1, voter |-> 3]]>>, <<>>>>>>)
        /\
        wallUp = (FALSE)
    )
----

_init ==
    /\ latestSeenAt = _TETrace[1].latestSeenAt
    /\ castHistory = _TETrace[1].castHistory
    /\ everLatestAt = _TETrace[1].everLatestAt
    /\ slot = _TETrace[1].slot
    /\ everLatest = _TETrace[1].everLatest
    /\ wallUp = _TETrace[1].wallUp
    /\ formedCerts = _TETrace[1].formedCerts
    /\ blockInfo = _TETrace[1].blockInfo
    /\ nextBlock = _TETrace[1].nextBlock
    /\ chan = _TETrace[1].chan
    /\ crashed = _TETrace[1].crashed
    /\ known = _TETrace[1].known
    /\ seenVotes = _TETrace[1].seenVotes
    /\ seenCerts = _TETrace[1].seenCerts
    /\ latestSeen = _TETrace[1].latestSeen
----

_next ==
    /\ \E i,j \in DOMAIN _TETrace:
        /\ \/ /\ j = i + 1
              /\ i = TLCGet("level")
        /\ latestSeenAt  = _TETrace[i].latestSeenAt
        /\ latestSeenAt' = _TETrace[j].latestSeenAt
        /\ castHistory  = _TETrace[i].castHistory
        /\ castHistory' = _TETrace[j].castHistory
        /\ everLatestAt  = _TETrace[i].everLatestAt
        /\ everLatestAt' = _TETrace[j].everLatestAt
        /\ slot  = _TETrace[i].slot
        /\ slot' = _TETrace[j].slot
        /\ everLatest  = _TETrace[i].everLatest
        /\ everLatest' = _TETrace[j].everLatest
        /\ wallUp  = _TETrace[i].wallUp
        /\ wallUp' = _TETrace[j].wallUp
        /\ formedCerts  = _TETrace[i].formedCerts
        /\ formedCerts' = _TETrace[j].formedCerts
        /\ blockInfo  = _TETrace[i].blockInfo
        /\ blockInfo' = _TETrace[j].blockInfo
        /\ nextBlock  = _TETrace[i].nextBlock
        /\ nextBlock' = _TETrace[j].nextBlock
        /\ chan  = _TETrace[i].chan
        /\ chan' = _TETrace[j].chan
        /\ crashed  = _TETrace[i].crashed
        /\ crashed' = _TETrace[j].crashed
        /\ known  = _TETrace[i].known
        /\ known' = _TETrace[j].known
        /\ seenVotes  = _TETrace[i].seenVotes
        /\ seenVotes' = _TETrace[j].seenVotes
        /\ seenCerts  = _TETrace[i].seenCerts
        /\ seenCerts' = _TETrace[j].seenCerts
        /\ latestSeen  = _TETrace[i].latestSeen
        /\ latestSeen' = _TETrace[j].latestSeen

\* Uncomment the ASSUME below to write the states of the error trace
\* to the given file in Json format. Note that you can pass any tuple
\* to `JsonSerialize`. For example, a sub-sequence of _TETrace.
    \* ASSUME
    \*     LET J == INSTANCE Json
    \*         IN J!JsonSerialize("S2_restart_G5.json", _TETrace)

=============================================================================

 Note that you can extract this module `Peras_TEExpression`
  to a dedicated file to reuse `expression` (the module in the 
  dedicated `Peras_TEExpression.tla` file takes precedence 
  over the module `Peras_TEExpression` below).

---- MODULE Peras_TEExpression ----
EXTENDS Sequences, TLCExt, Toolbox, Peras, Naturals, TLC

expression == 
    [
        \* To hide variables of the `Peras` spec from the error trace,
        \* remove the variables below.  The trace will be written in the order
        \* of the fields of this record.
        latestSeenAt |-> latestSeenAt
        ,castHistory |-> castHistory
        ,everLatestAt |-> everLatestAt
        ,slot |-> slot
        ,everLatest |-> everLatest
        ,wallUp |-> wallUp
        ,formedCerts |-> formedCerts
        ,blockInfo |-> blockInfo
        ,nextBlock |-> nextBlock
        ,chan |-> chan
        ,crashed |-> crashed
        ,known |-> known
        ,seenVotes |-> seenVotes
        ,seenCerts |-> seenCerts
        ,latestSeen |-> latestSeen
        
        \* Put additional constant-, state-, and action-level expressions here:
        \* ,_stateNumber |-> _TEPosition
        \* ,_latestSeenAtUnchanged |-> latestSeenAt = latestSeenAt'
        
        \* Format the `latestSeenAt` variable as Json value.
        \* ,_latestSeenAtJson |->
        \*     LET J == INSTANCE Json
        \*     IN J!ToJson(latestSeenAt)
        
        \* Lastly, you may build expressions over arbitrary sets of states by
        \* leveraging the _TETrace operator.  For example, this is how to
        \* count the number of times a spec variable changed up to the current
        \* state in the trace.
        \* ,_latestSeenAtModCount |->
        \*     LET F[s \in DOMAIN _TETrace] ==
        \*         IF s = 1 THEN 0
        \*         ELSE IF _TETrace[s].latestSeenAt # _TETrace[s-1].latestSeenAt
        \*             THEN 1 + F[s-1] ELSE F[s-1]
        \*     IN F[_TEPosition - 1]
    ]

=============================================================================



Parsing and semantic processing can take forever if the trace below is long.
 In this case, it is advised to uncomment the module below to deserialize the
 trace from a generated binary file.

\*
\*---- MODULE Peras_TETrace ----
\*EXTENDS IOUtils, Peras, TLC
\*
\*trace == IODeserialize("S2_restart_G5.bin", TRUE)
\*
\*=============================================================================
\*

---- MODULE Peras_TETrace ----
EXTENDS Peras, TLC

trace == 
    <<
    ([blockInfo |-> <<>>,seenVotes |-> <<{}, {}, {}>>,formedCerts |-> {},seenCerts |-> <<{}, {}, {}>>,slot |-> 0,nextBlock |-> 1,latestSeen |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,latestSeenAt |-> <<0, 0, 0>>,known |-> <<{}, {}, {}>>,castHistory |-> <<{}, {}, {}>>,everLatestAt |-> <<0, 0, 0>>,crashed |-> <<FALSE, FALSE, FALSE>>,everLatest |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,chan |-> <<<<<<>>, <<>>, <<>>>>, <<<<>>, <<>>, <<>>>>, <<<<>>, <<>>, <<>>>>>>,wallUp |-> FALSE]),
    ([blockInfo |-> <<>>,seenVotes |-> <<{}, {}, {}>>,formedCerts |-> {},seenCerts |-> <<{}, {}, {}>>,slot |-> 1,nextBlock |-> 1,latestSeen |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,latestSeenAt |-> <<0, 0, 0>>,known |-> <<{}, {}, {}>>,castHistory |-> <<{}, {}, {}>>,everLatestAt |-> <<0, 0, 0>>,crashed |-> <<FALSE, FALSE, FALSE>>,everLatest |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,chan |-> <<<<<<>>, <<>>, <<>>>>, <<<<>>, <<>>, <<>>>>, <<<<>>, <<>>, <<>>>>>>,wallUp |-> FALSE]),
    ([blockInfo |-> <<>>,seenVotes |-> <<{}, {}, {}>>,formedCerts |-> {},seenCerts |-> <<{}, {}, {}>>,slot |-> 2,nextBlock |-> 1,latestSeen |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,latestSeenAt |-> <<0, 0, 0>>,known |-> <<{}, {}, {}>>,castHistory |-> <<{}, {}, {}>>,everLatestAt |-> <<0, 0, 0>>,crashed |-> <<FALSE, FALSE, FALSE>>,everLatest |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,chan |-> <<<<<<>>, <<>>, <<>>>>, <<<<>>, <<>>, <<>>>>, <<<<>>, <<>>, <<>>>>>>,wallUp |-> FALSE]),
    ([blockInfo |-> <<>>,seenVotes |-> <<{}, {}, {}>>,formedCerts |-> {},seenCerts |-> <<{}, {}, {}>>,slot |-> 3,nextBlock |-> 1,latestSeen |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,latestSeenAt |-> <<0, 0, 0>>,known |-> <<{}, {}, {}>>,castHistory |-> <<{}, {}, {}>>,everLatestAt |-> <<0, 0, 0>>,crashed |-> <<FALSE, FALSE, FALSE>>,everLatest |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,chan |-> <<<<<<>>, <<>>, <<>>>>, <<<<>>, <<>>, <<>>>>, <<<<>>, <<>>, <<>>>>>>,wallUp |-> FALSE]),
    ([blockInfo |-> <<[slot |-> 3, parent |-> 0, creator |-> 1, cert |-> [round |-> -1, block |-> 0]]>>,seenVotes |-> <<{}, {}, {}>>,formedCerts |-> {},seenCerts |-> <<{}, {}, {}>>,slot |-> 3,nextBlock |-> 2,latestSeen |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,latestSeenAt |-> <<0, 0, 0>>,known |-> <<{1}, {}, {}>>,castHistory |-> <<{}, {}, {}>>,everLatestAt |-> <<0, 0, 0>>,crashed |-> <<FALSE, FALSE, FALSE>>,everLatest |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,chan |-> <<<<<<>>, <<[type |-> "block", body |-> 1]>>, <<[type |-> "block", body |-> 1]>>>>, <<<<>>, <<>>, <<>>>>, <<<<>>, <<>>, <<>>>>>>,wallUp |-> FALSE]),
    ([blockInfo |-> <<[slot |-> 3, parent |-> 0, creator |-> 1, cert |-> [round |-> -1, block |-> 0]]>>,seenVotes |-> <<{}, {}, {}>>,formedCerts |-> {},seenCerts |-> <<{}, {}, {}>>,slot |-> 3,nextBlock |-> 2,latestSeen |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,latestSeenAt |-> <<0, 0, 0>>,known |-> <<{1}, {}, {1}>>,castHistory |-> <<{}, {}, {}>>,everLatestAt |-> <<0, 0, 0>>,crashed |-> <<FALSE, FALSE, FALSE>>,everLatest |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,chan |-> <<<<<<>>, <<[type |-> "block", body |-> 1]>>, <<>>>>, <<<<>>, <<>>, <<>>>>, <<<<>>, <<>>, <<>>>>>>,wallUp |-> FALSE]),
    ([blockInfo |-> <<[slot |-> 3, parent |-> 0, creator |-> 1, cert |-> [round |-> -1, block |-> 0]]>>,seenVotes |-> <<{}, {}, {}>>,formedCerts |-> {},seenCerts |-> <<{}, {}, {}>>,slot |-> 4,nextBlock |-> 2,latestSeen |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,latestSeenAt |-> <<0, 0, 0>>,known |-> <<{1}, {}, {1}>>,castHistory |-> <<{}, {}, {}>>,everLatestAt |-> <<0, 0, 0>>,crashed |-> <<FALSE, FALSE, FALSE>>,everLatest |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,chan |-> <<<<<<>>, <<[type |-> "block", body |-> 1]>>, <<>>>>, <<<<>>, <<>>, <<>>>>, <<<<>>, <<>>, <<>>>>>>,wallUp |-> FALSE]),
    ([blockInfo |-> <<[slot |-> 3, parent |-> 0, creator |-> 1, cert |-> [round |-> -1, block |-> 0]]>>,seenVotes |-> <<{}, {}, {}>>,formedCerts |-> {},seenCerts |-> <<{}, {}, {}>>,slot |-> 4,nextBlock |-> 2,latestSeen |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,latestSeenAt |-> <<0, 0, 0>>,known |-> <<{1}, {}, {1}>>,castHistory |-> <<{}, {}, {}>>,everLatestAt |-> <<0, 0, 0>>,crashed |-> <<FALSE, TRUE, FALSE>>,everLatest |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,chan |-> <<<<<<>>, <<[type |-> "block", body |-> 1]>>, <<>>>>, <<<<>>, <<>>, <<>>>>, <<<<>>, <<>>, <<>>>>>>,wallUp |-> FALSE]),
    ([blockInfo |-> <<[slot |-> 3, parent |-> 0, creator |-> 1, cert |-> [round |-> -1, block |-> 0]]>>,seenVotes |-> <<{}, {}, {}>>,formedCerts |-> {},seenCerts |-> <<{}, {}, {}>>,slot |-> 4,nextBlock |-> 2,latestSeen |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,latestSeenAt |-> <<0, 0, 0>>,known |-> <<{1}, {}, {1}>>,castHistory |-> <<{}, {}, {}>>,everLatestAt |-> <<0, 0, 0>>,crashed |-> <<TRUE, TRUE, FALSE>>,everLatest |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,chan |-> <<<<<<>>, <<[type |-> "block", body |-> 1]>>, <<>>>>, <<<<>>, <<>>, <<>>>>, <<<<>>, <<>>, <<>>>>>>,wallUp |-> FALSE]),
    ([blockInfo |-> <<[slot |-> 3, parent |-> 0, creator |-> 1, cert |-> [round |-> -1, block |-> 0]]>>,seenVotes |-> <<{}, {}, {}>>,formedCerts |-> {},seenCerts |-> <<{}, {}, {}>>,slot |-> 4,nextBlock |-> 2,latestSeen |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,latestSeenAt |-> <<0, 0, 0>>,known |-> <<{1}, {}, {1}>>,castHistory |-> <<{}, {}, {}>>,everLatestAt |-> <<0, 0, 0>>,crashed |-> <<TRUE, FALSE, FALSE>>,everLatest |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,chan |-> <<<<<<>>, <<[type |-> "block", body |-> 1]>>, <<>>>>, <<<<>>, <<>>, <<>>>>, <<<<>>, <<>>, <<>>>>>>,wallUp |-> FALSE]),
    ([blockInfo |-> <<[slot |-> 3, parent |-> 0, creator |-> 1, cert |-> [round |-> -1, block |-> 0]]>>,seenVotes |-> <<{}, {}, {}>>,formedCerts |-> {},seenCerts |-> <<{}, {}, {}>>,slot |-> 4,nextBlock |-> 2,latestSeen |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,latestSeenAt |-> <<0, 0, 0>>,known |-> <<{1}, {1}, {1}>>,castHistory |-> <<{}, {}, {}>>,everLatestAt |-> <<0, 0, 0>>,crashed |-> <<TRUE, FALSE, FALSE>>,everLatest |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,chan |-> <<<<<<>>, <<>>, <<>>>>, <<<<>>, <<>>, <<>>>>, <<<<>>, <<>>, <<>>>>>>,wallUp |-> FALSE]),
    ([blockInfo |-> <<[slot |-> 3, parent |-> 0, creator |-> 1, cert |-> [round |-> -1, block |-> 0]]>>,seenVotes |-> <<{}, {}, {}>>,formedCerts |-> {},seenCerts |-> <<{}, {}, {}>>,slot |-> 5,nextBlock |-> 2,latestSeen |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,latestSeenAt |-> <<0, 0, 0>>,known |-> <<{1}, {1}, {1}>>,castHistory |-> <<{}, {}, {}>>,everLatestAt |-> <<0, 0, 0>>,crashed |-> <<TRUE, FALSE, FALSE>>,everLatest |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,chan |-> <<<<<<>>, <<>>, <<>>>>, <<<<>>, <<>>, <<>>>>, <<<<>>, <<>>, <<>>>>>>,wallUp |-> FALSE]),
    ([blockInfo |-> <<[slot |-> 3, parent |-> 0, creator |-> 1, cert |-> [round |-> -1, block |-> 0]]>>,seenVotes |-> <<{}, {}, {}>>,formedCerts |-> {},seenCerts |-> <<{}, {}, {}>>,slot |-> 6,nextBlock |-> 2,latestSeen |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,latestSeenAt |-> <<0, 0, 0>>,known |-> <<{1}, {1}, {1}>>,castHistory |-> <<{}, {}, {}>>,everLatestAt |-> <<0, 0, 0>>,crashed |-> <<TRUE, FALSE, FALSE>>,everLatest |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,chan |-> <<<<<<>>, <<>>, <<>>>>, <<<<>>, <<>>, <<>>>>, <<<<>>, <<>>, <<>>>>>>,wallUp |-> FALSE]),
    ([blockInfo |-> <<[slot |-> 3, parent |-> 0, creator |-> 1, cert |-> [round |-> -1, block |-> 0]]>>,seenVotes |-> <<{}, {}, {}>>,formedCerts |-> {},seenCerts |-> <<{}, {}, {}>>,slot |-> 6,nextBlock |-> 2,latestSeen |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,latestSeenAt |-> <<0, 0, 0>>,known |-> <<{1}, {1}, {1}>>,castHistory |-> <<{}, {}, {}>>,everLatestAt |-> <<0, 0, 0>>,crashed |-> <<TRUE, FALSE, TRUE>>,everLatest |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,chan |-> <<<<<<>>, <<>>, <<>>>>, <<<<>>, <<>>, <<>>>>, <<<<>>, <<>>, <<>>>>>>,wallUp |-> FALSE]),
    ([blockInfo |-> <<[slot |-> 3, parent |-> 0, creator |-> 1, cert |-> [round |-> -1, block |-> 0]]>>,seenVotes |-> <<{}, {}, {}>>,formedCerts |-> {},seenCerts |-> <<{}, {}, {}>>,slot |-> 7,nextBlock |-> 2,latestSeen |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,latestSeenAt |-> <<0, 0, 0>>,known |-> <<{1}, {1}, {1}>>,castHistory |-> <<{}, {}, {}>>,everLatestAt |-> <<0, 0, 0>>,crashed |-> <<TRUE, FALSE, TRUE>>,everLatest |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,chan |-> <<<<<<>>, <<>>, <<>>>>, <<<<>>, <<>>, <<>>>>, <<<<>>, <<>>, <<>>>>>>,wallUp |-> FALSE]),
    ([blockInfo |-> <<[slot |-> 3, parent |-> 0, creator |-> 1, cert |-> [round |-> -1, block |-> 0]], [slot |-> 7, parent |-> 1, creator |-> 2, cert |-> [round |-> -1, block |-> 0]]>>,seenVotes |-> <<{}, {}, {}>>,formedCerts |-> {},seenCerts |-> <<{}, {}, {}>>,slot |-> 7,nextBlock |-> 3,latestSeen |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,latestSeenAt |-> <<0, 0, 0>>,known |-> <<{1}, {1, 2}, {1}>>,castHistory |-> <<{}, {}, {}>>,everLatestAt |-> <<0, 0, 0>>,crashed |-> <<TRUE, FALSE, TRUE>>,everLatest |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,chan |-> <<<<<<>>, <<>>, <<>>>>, <<<<[type |-> "block", body |-> 2]>>, <<>>, <<[type |-> "block", body |-> 2]>>>>, <<<<>>, <<>>, <<>>>>>>,wallUp |-> FALSE]),
    ([blockInfo |-> <<[slot |-> 3, parent |-> 0, creator |-> 1, cert |-> [round |-> -1, block |-> 0]], [slot |-> 7, parent |-> 1, creator |-> 2, cert |-> [round |-> -1, block |-> 0]]>>,seenVotes |-> <<{}, {}, {}>>,formedCerts |-> {},seenCerts |-> <<{}, {}, {}>>,slot |-> 7,nextBlock |-> 3,latestSeen |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,latestSeenAt |-> <<0, 0, 0>>,known |-> <<{1}, {1, 2}, {1}>>,castHistory |-> <<{}, {}, {}>>,everLatestAt |-> <<0, 0, 0>>,crashed |-> <<FALSE, FALSE, TRUE>>,everLatest |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,chan |-> <<<<<<>>, <<>>, <<>>>>, <<<<[type |-> "block", body |-> 2]>>, <<>>, <<[type |-> "block", body |-> 2]>>>>, <<<<>>, <<>>, <<>>>>>>,wallUp |-> FALSE]),
    ([blockInfo |-> <<[slot |-> 3, parent |-> 0, creator |-> 1, cert |-> [round |-> -1, block |-> 0]], [slot |-> 7, parent |-> 1, creator |-> 2, cert |-> [round |-> -1, block |-> 0]]>>,seenVotes |-> <<{}, {}, {}>>,formedCerts |-> {},seenCerts |-> <<{}, {}, {}>>,slot |-> 8,nextBlock |-> 3,latestSeen |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,latestSeenAt |-> <<0, 0, 0>>,known |-> <<{1}, {1, 2}, {1}>>,castHistory |-> <<{}, {}, {}>>,everLatestAt |-> <<0, 0, 0>>,crashed |-> <<FALSE, FALSE, TRUE>>,everLatest |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,chan |-> <<<<<<>>, <<>>, <<>>>>, <<<<[type |-> "block", body |-> 2]>>, <<>>, <<[type |-> "block", body |-> 2]>>>>, <<<<>>, <<>>, <<>>>>>>,wallUp |-> FALSE]),
    ([blockInfo |-> <<[slot |-> 3, parent |-> 0, creator |-> 1, cert |-> [round |-> -1, block |-> 0]], [slot |-> 7, parent |-> 1, creator |-> 2, cert |-> [round |-> -1, block |-> 0]]>>,seenVotes |-> <<{}, {}, {}>>,formedCerts |-> {},seenCerts |-> <<{}, {}, {}>>,slot |-> 9,nextBlock |-> 3,latestSeen |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,latestSeenAt |-> <<0, 0, 0>>,known |-> <<{1}, {1, 2}, {1}>>,castHistory |-> <<{}, {}, {}>>,everLatestAt |-> <<0, 0, 0>>,crashed |-> <<FALSE, FALSE, TRUE>>,everLatest |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,chan |-> <<<<<<>>, <<>>, <<>>>>, <<<<[type |-> "block", body |-> 2]>>, <<>>, <<[type |-> "block", body |-> 2]>>>>, <<<<>>, <<>>, <<>>>>>>,wallUp |-> FALSE]),
    ([blockInfo |-> <<[slot |-> 3, parent |-> 0, creator |-> 1, cert |-> [round |-> -1, block |-> 0]], [slot |-> 7, parent |-> 1, creator |-> 2, cert |-> [round |-> -1, block |-> 0]]>>,seenVotes |-> <<{}, {}, {}>>,formedCerts |-> {},seenCerts |-> <<{}, {}, {}>>,slot |-> 10,nextBlock |-> 3,latestSeen |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,latestSeenAt |-> <<0, 0, 0>>,known |-> <<{1}, {1, 2}, {1}>>,castHistory |-> <<{}, {}, {}>>,everLatestAt |-> <<0, 0, 0>>,crashed |-> <<FALSE, FALSE, TRUE>>,everLatest |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,chan |-> <<<<<<>>, <<>>, <<>>>>, <<<<[type |-> "block", body |-> 2]>>, <<>>, <<[type |-> "block", body |-> 2]>>>>, <<<<>>, <<>>, <<>>>>>>,wallUp |-> FALSE]),
    ([blockInfo |-> <<[slot |-> 3, parent |-> 0, creator |-> 1, cert |-> [round |-> -1, block |-> 0]], [slot |-> 7, parent |-> 1, creator |-> 2, cert |-> [round |-> -1, block |-> 0]]>>,seenVotes |-> <<{}, {[round |-> 5, block |-> 2, voter |-> 2]}, {}>>,formedCerts |-> {},seenCerts |-> <<{}, {}, {}>>,slot |-> 10,nextBlock |-> 3,latestSeen |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,latestSeenAt |-> <<0, 0, 0>>,known |-> <<{1}, {1, 2}, {1}>>,castHistory |-> <<{}, {[round |-> 5, block |-> 2, ok |-> TRUE]}, {}>>,everLatestAt |-> <<0, 0, 0>>,crashed |-> <<FALSE, FALSE, TRUE>>,everLatest |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,chan |-> <<<<<<>>, <<>>, <<>>>>, <<<<[type |-> "block", body |-> 2], [type |-> "vote", body |-> [round |-> 5, block |-> 2, voter |-> 2]]>>, <<>>, <<[type |-> "block", body |-> 2], [type |-> "vote", body |-> [round |-> 5, block |-> 2, voter |-> 2]]>>>>, <<<<>>, <<>>, <<>>>>>>,wallUp |-> FALSE]),
    ([blockInfo |-> <<[slot |-> 3, parent |-> 0, creator |-> 1, cert |-> [round |-> -1, block |-> 0]], [slot |-> 7, parent |-> 1, creator |-> 2, cert |-> [round |-> -1, block |-> 0]]>>,seenVotes |-> <<{[round |-> 5, block |-> 1, voter |-> 1]}, {[round |-> 5, block |-> 2, voter |-> 2]}, {}>>,formedCerts |-> {},seenCerts |-> <<{}, {}, {}>>,slot |-> 10,nextBlock |-> 3,latestSeen |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,latestSeenAt |-> <<0, 0, 0>>,known |-> <<{1}, {1, 2}, {1}>>,castHistory |-> <<{[round |-> 5, block |-> 1, ok |-> TRUE]}, {[round |-> 5, block |-> 2, ok |-> TRUE]}, {}>>,everLatestAt |-> <<0, 0, 0>>,crashed |-> <<FALSE, FALSE, TRUE>>,everLatest |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,chan |-> <<<<<<>>, <<[type |-> "vote", body |-> [round |-> 5, block |-> 1, voter |-> 1]]>>, <<[type |-> "vote", body |-> [round |-> 5, block |-> 1, voter |-> 1]]>>>>, <<<<[type |-> "block", body |-> 2], [type |-> "vote", body |-> [round |-> 5, block |-> 2, voter |-> 2]]>>, <<>>, <<[type |-> "block", body |-> 2], [type |-> "vote", body |-> [round |-> 5, block |-> 2, voter |-> 2]]>>>>, <<<<>>, <<>>, <<>>>>>>,wallUp |-> FALSE]),
    ([blockInfo |-> <<[slot |-> 3, parent |-> 0, creator |-> 1, cert |-> [round |-> -1, block |-> 0]], [slot |-> 7, parent |-> 1, creator |-> 2, cert |-> [round |-> -1, block |-> 0]]>>,seenVotes |-> <<{[round |-> 5, block |-> 1, voter |-> 1]}, {[round |-> 5, block |-> 1, voter |-> 1], [round |-> 5, block |-> 2, voter |-> 2]}, {}>>,formedCerts |-> {},seenCerts |-> <<{}, {}, {}>>,slot |-> 10,nextBlock |-> 3,latestSeen |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,latestSeenAt |-> <<0, 0, 0>>,known |-> <<{1}, {1, 2}, {1}>>,castHistory |-> <<{[round |-> 5, block |-> 1, ok |-> TRUE]}, {[round |-> 5, block |-> 2, ok |-> TRUE]}, {}>>,everLatestAt |-> <<0, 0, 0>>,crashed |-> <<FALSE, FALSE, TRUE>>,everLatest |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,chan |-> <<<<<<>>, <<>>, <<[type |-> "vote", body |-> [round |-> 5, block |-> 1, voter |-> 1]]>>>>, <<<<[type |-> "block", body |-> 2], [type |-> "vote", body |-> [round |-> 5, block |-> 2, voter |-> 2]]>>, <<>>, <<[type |-> "block", body |-> 2], [type |-> "vote", body |-> [round |-> 5, block |-> 2, voter |-> 2]]>>>>, <<<<>>, <<>>, <<>>>>>>,wallUp |-> FALSE]),
    ([blockInfo |-> <<[slot |-> 3, parent |-> 0, creator |-> 1, cert |-> [round |-> -1, block |-> 0]], [slot |-> 7, parent |-> 1, creator |-> 2, cert |-> [round |-> -1, block |-> 0]]>>,seenVotes |-> <<{[round |-> 5, block |-> 1, voter |-> 1]}, {[round |-> 5, block |-> 1, voter |-> 1], [round |-> 5, block |-> 2, voter |-> 2]}, {}>>,formedCerts |-> {},seenCerts |-> <<{}, {}, {}>>,slot |-> 10,nextBlock |-> 3,latestSeen |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,latestSeenAt |-> <<0, 0, 0>>,known |-> <<{1, 2}, {1, 2}, {1}>>,castHistory |-> <<{[round |-> 5, block |-> 1, ok |-> TRUE]}, {[round |-> 5, block |-> 2, ok |-> TRUE]}, {}>>,everLatestAt |-> <<0, 0, 0>>,crashed |-> <<FALSE, FALSE, TRUE>>,everLatest |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,chan |-> <<<<<<>>, <<>>, <<[type |-> "vote", body |-> [round |-> 5, block |-> 1, voter |-> 1]]>>>>, <<<<[type |-> "vote", body |-> [round |-> 5, block |-> 2, voter |-> 2]]>>, <<>>, <<[type |-> "block", body |-> 2], [type |-> "vote", body |-> [round |-> 5, block |-> 2, voter |-> 2]]>>>>, <<<<>>, <<>>, <<>>>>>>,wallUp |-> FALSE]),
    ([blockInfo |-> <<[slot |-> 3, parent |-> 0, creator |-> 1, cert |-> [round |-> -1, block |-> 0]], [slot |-> 7, parent |-> 1, creator |-> 2, cert |-> [round |-> -1, block |-> 0]]>>,seenVotes |-> <<{[round |-> 5, block |-> 1, voter |-> 1], [round |-> 5, block |-> 2, voter |-> 2]}, {[round |-> 5, block |-> 1, voter |-> 1], [round |-> 5, block |-> 2, voter |-> 2]}, {}>>,formedCerts |-> {},seenCerts |-> <<{}, {}, {}>>,slot |-> 10,nextBlock |-> 3,latestSeen |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,latestSeenAt |-> <<0, 0, 0>>,known |-> <<{1, 2}, {1, 2}, {1}>>,castHistory |-> <<{[round |-> 5, block |-> 1, ok |-> TRUE]}, {[round |-> 5, block |-> 2, ok |-> TRUE]}, {}>>,everLatestAt |-> <<0, 0, 0>>,crashed |-> <<FALSE, FALSE, TRUE>>,everLatest |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,chan |-> <<<<<<>>, <<>>, <<[type |-> "vote", body |-> [round |-> 5, block |-> 1, voter |-> 1]]>>>>, <<<<>>, <<>>, <<[type |-> "block", body |-> 2], [type |-> "vote", body |-> [round |-> 5, block |-> 2, voter |-> 2]]>>>>, <<<<>>, <<>>, <<>>>>>>,wallUp |-> FALSE]),
    ([blockInfo |-> <<[slot |-> 3, parent |-> 0, creator |-> 1, cert |-> [round |-> -1, block |-> 0]], [slot |-> 7, parent |-> 1, creator |-> 2, cert |-> [round |-> -1, block |-> 0]]>>,seenVotes |-> <<{[round |-> 5, block |-> 1, voter |-> 1], [round |-> 5, block |-> 2, voter |-> 2]}, {}, {}>>,formedCerts |-> {},seenCerts |-> <<{}, {}, {}>>,slot |-> 10,nextBlock |-> 3,latestSeen |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,latestSeenAt |-> <<0, 0, 0>>,known |-> <<{1, 2}, {1, 2}, {1}>>,castHistory |-> <<{[round |-> 5, block |-> 1, ok |-> TRUE]}, {[round |-> 5, block |-> 2, ok |-> TRUE]}, {}>>,everLatestAt |-> <<0, 0, 0>>,crashed |-> <<FALSE, TRUE, TRUE>>,everLatest |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,chan |-> <<<<<<>>, <<>>, <<[type |-> "vote", body |-> [round |-> 5, block |-> 1, voter |-> 1]]>>>>, <<<<>>, <<>>, <<[type |-> "block", body |-> 2], [type |-> "vote", body |-> [round |-> 5, block |-> 2, voter |-> 2]]>>>>, <<<<>>, <<>>, <<>>>>>>,wallUp |-> FALSE]),
    ([blockInfo |-> <<[slot |-> 3, parent |-> 0, creator |-> 1, cert |-> [round |-> -1, block |-> 0]], [slot |-> 7, parent |-> 1, creator |-> 2, cert |-> [round |-> -1, block |-> 0]]>>,seenVotes |-> <<{[round |-> 5, block |-> 1, voter |-> 1], [round |-> 5, block |-> 2, voter |-> 2]}, {}, {}>>,formedCerts |-> {},seenCerts |-> <<{}, {}, {}>>,slot |-> 10,nextBlock |-> 3,latestSeen |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,latestSeenAt |-> <<0, 0, 0>>,known |-> <<{1, 2}, {1, 2}, {1}>>,castHistory |-> <<{[round |-> 5, block |-> 1, ok |-> TRUE]}, {[round |-> 5, block |-> 2, ok |-> TRUE]}, {}>>,everLatestAt |-> <<0, 0, 0>>,crashed |-> <<FALSE, TRUE, FALSE>>,everLatest |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,chan |-> <<<<<<>>, <<>>, <<[type |-> "vote", body |-> [round |-> 5, block |-> 1, voter |-> 1]]>>>>, <<<<>>, <<>>, <<[type |-> "block", body |-> 2], [type |-> "vote", body |-> [round |-> 5, block |-> 2, voter |-> 2]]>>>>, <<<<>>, <<>>, <<>>>>>>,wallUp |-> FALSE]),
    ([blockInfo |-> <<[slot |-> 3, parent |-> 0, creator |-> 1, cert |-> [round |-> -1, block |-> 0]], [slot |-> 7, parent |-> 1, creator |-> 2, cert |-> [round |-> -1, block |-> 0]]>>,seenVotes |-> <<{[round |-> 5, block |-> 1, voter |-> 1], [round |-> 5, block |-> 2, voter |-> 2]}, {}, {[round |-> 5, block |-> 1, voter |-> 3]}>>,formedCerts |-> {},seenCerts |-> <<{}, {}, {}>>,slot |-> 10,nextBlock |-> 3,latestSeen |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,latestSeenAt |-> <<0, 0, 0>>,known |-> <<{1, 2}, {1, 2}, {1}>>,castHistory |-> <<{[round |-> 5, block |-> 1, ok |-> TRUE]}, {[round |-> 5, block |-> 2, ok |-> TRUE]}, {[round |-> 5, block |-> 1, ok |-> TRUE]}>>,everLatestAt |-> <<0, 0, 0>>,crashed |-> <<FALSE, TRUE, FALSE>>,everLatest |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,chan |-> <<<<<<>>, <<>>, <<[type |-> "vote", body |-> [round |-> 5, block |-> 1, voter |-> 1]]>>>>, <<<<>>, <<>>, <<[type |-> "block", body |-> 2], [type |-> "vote", body |-> [round |-> 5, block |-> 2, voter |-> 2]]>>>>, <<<<[type |-> "vote", body |-> [round |-> 5, block |-> 1, voter |-> 3]]>>, <<[type |-> "vote", body |-> [round |-> 5, block |-> 1, voter |-> 3]]>>, <<>>>>>>,wallUp |-> FALSE]),
    ([blockInfo |-> <<[slot |-> 3, parent |-> 0, creator |-> 1, cert |-> [round |-> -1, block |-> 0]], [slot |-> 7, parent |-> 1, creator |-> 2, cert |-> [round |-> -1, block |-> 0]]>>,seenVotes |-> <<{}, {}, {[round |-> 5, block |-> 1, voter |-> 3]}>>,formedCerts |-> {},seenCerts |-> <<{}, {}, {}>>,slot |-> 10,nextBlock |-> 3,latestSeen |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,latestSeenAt |-> <<0, 0, 0>>,known |-> <<{1, 2}, {1, 2}, {1}>>,castHistory |-> <<{[round |-> 5, block |-> 1, ok |-> TRUE]}, {[round |-> 5, block |-> 2, ok |-> TRUE]}, {[round |-> 5, block |-> 1, ok |-> TRUE]}>>,everLatestAt |-> <<0, 0, 0>>,crashed |-> <<TRUE, TRUE, FALSE>>,everLatest |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,chan |-> <<<<<<>>, <<>>, <<[type |-> "vote", body |-> [round |-> 5, block |-> 1, voter |-> 1]]>>>>, <<<<>>, <<>>, <<[type |-> "block", body |-> 2], [type |-> "vote", body |-> [round |-> 5, block |-> 2, voter |-> 2]]>>>>, <<<<[type |-> "vote", body |-> [round |-> 5, block |-> 1, voter |-> 3]]>>, <<[type |-> "vote", body |-> [round |-> 5, block |-> 1, voter |-> 3]]>>, <<>>>>>>,wallUp |-> FALSE]),
    ([blockInfo |-> <<[slot |-> 3, parent |-> 0, creator |-> 1, cert |-> [round |-> -1, block |-> 0]], [slot |-> 7, parent |-> 1, creator |-> 2, cert |-> [round |-> -1, block |-> 0]]>>,seenVotes |-> <<{}, {}, {[round |-> 5, block |-> 1, voter |-> 1], [round |-> 5, block |-> 1, voter |-> 3]}>>,formedCerts |-> {},seenCerts |-> <<{}, {}, {}>>,slot |-> 10,nextBlock |-> 3,latestSeen |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,latestSeenAt |-> <<0, 0, 0>>,known |-> <<{1, 2}, {1, 2}, {1}>>,castHistory |-> <<{[round |-> 5, block |-> 1, ok |-> TRUE]}, {[round |-> 5, block |-> 2, ok |-> TRUE]}, {[round |-> 5, block |-> 1, ok |-> TRUE]}>>,everLatestAt |-> <<0, 0, 0>>,crashed |-> <<TRUE, TRUE, FALSE>>,everLatest |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,chan |-> <<<<<<>>, <<>>, <<>>>>, <<<<>>, <<>>, <<[type |-> "block", body |-> 2], [type |-> "vote", body |-> [round |-> 5, block |-> 2, voter |-> 2]]>>>>, <<<<[type |-> "vote", body |-> [round |-> 5, block |-> 1, voter |-> 3]]>>, <<[type |-> "vote", body |-> [round |-> 5, block |-> 1, voter |-> 3]]>>, <<>>>>>>,wallUp |-> FALSE]),
    ([blockInfo |-> <<[slot |-> 3, parent |-> 0, creator |-> 1, cert |-> [round |-> -1, block |-> 0]], [slot |-> 7, parent |-> 1, creator |-> 2, cert |-> [round |-> -1, block |-> 0]]>>,seenVotes |-> <<{}, {}, {[round |-> 5, block |-> 1, voter |-> 1], [round |-> 5, block |-> 1, voter |-> 3]}>>,formedCerts |-> {},seenCerts |-> <<{}, {}, {}>>,slot |-> 10,nextBlock |-> 3,latestSeen |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,latestSeenAt |-> <<0, 0, 0>>,known |-> <<{1, 2}, {1, 2}, {1}>>,castHistory |-> <<{[round |-> 5, block |-> 1, ok |-> TRUE]}, {[round |-> 5, block |-> 2, ok |-> TRUE]}, {[round |-> 5, block |-> 1, ok |-> TRUE]}>>,everLatestAt |-> <<0, 0, 0>>,crashed |-> <<FALSE, TRUE, FALSE>>,everLatest |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,chan |-> <<<<<<>>, <<>>, <<>>>>, <<<<>>, <<>>, <<[type |-> "block", body |-> 2], [type |-> "vote", body |-> [round |-> 5, block |-> 2, voter |-> 2]]>>>>, <<<<[type |-> "vote", body |-> [round |-> 5, block |-> 1, voter |-> 3]]>>, <<[type |-> "vote", body |-> [round |-> 5, block |-> 1, voter |-> 3]]>>, <<>>>>>>,wallUp |-> FALSE]),
    ([blockInfo |-> <<[slot |-> 3, parent |-> 0, creator |-> 1, cert |-> [round |-> -1, block |-> 0]], [slot |-> 7, parent |-> 1, creator |-> 2, cert |-> [round |-> -1, block |-> 0]]>>,seenVotes |-> <<{[round |-> 5, block |-> 2, voter |-> 1]}, {}, {[round |-> 5, block |-> 1, voter |-> 1], [round |-> 5, block |-> 1, voter |-> 3]}>>,formedCerts |-> {},seenCerts |-> <<{}, {}, {}>>,slot |-> 10,nextBlock |-> 3,latestSeen |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,latestSeenAt |-> <<0, 0, 0>>,known |-> <<{1, 2}, {1, 2}, {1}>>,castHistory |-> <<{[round |-> 5, block |-> 1, ok |-> TRUE], [round |-> 5, block |-> 2, ok |-> TRUE]}, {[round |-> 5, block |-> 2, ok |-> TRUE]}, {[round |-> 5, block |-> 1, ok |-> TRUE]}>>,everLatestAt |-> <<0, 0, 0>>,crashed |-> <<FALSE, TRUE, FALSE>>,everLatest |-> <<[round |-> -1, block |-> 0], [round |-> -1, block |-> 0], [round |-> -1, block |-> 0]>>,chan |-> <<<<<<>>, <<[type |-> "vote", body |-> [round |-> 5, block |-> 2, voter |-> 1]]>>, <<[type |-> "vote", body |-> [round |-> 5, block |-> 2, voter |-> 1]]>>>>, <<<<>>, <<>>, <<[type |-> "block", body |-> 2], [type |-> "vote", body |-> [round |-> 5, block |-> 2, voter |-> 2]]>>>>, <<<<[type |-> "vote", body |-> [round |-> 5, block |-> 1, voter |-> 3]]>>, <<[type |-> "vote", body |-> [round |-> 5, block |-> 1, voter |-> 3]]>>, <<>>>>>>,wallUp |-> FALSE])
    >>
----


=============================================================================

---- CONFIG S2_restart_G5 ----
CONSTANTS
    N = 3
    Honest = { 1 , 2 , 3 }
    AdvW = 1
    U = 2
    L = 1
    Lmax = 100
    A = 3
    R = 3
    K = 4
    B = 2
    Tau = 2
    Delta = 1
    Rboot = 1
    MaxSlot = 11
    MaxBlock = 4
    Horizon = 1000
    AllowCrash = TRUE
    AllowPartition = FALSE
    AllowAdversaryBlocks = FALSE
    Isolated = { }
    VR1ALowerBound = TRUE
    NeedCertMinRound2 = TRUE
    CertsFromBlocks = TRUE
    History = FALSE

INVARIANT
    _inv

CHECK_DEADLOCK
    \* CHECK_DEADLOCK off because of PROPERTY or INVARIANT above.
    FALSE

INIT
    _init

NEXT
    _next

CONSTANT
    _TETrace <- _trace

ALIAS
    _expression
=============================================================================
\* Generated on Wed Dec 30 18:05:07 GMT+04:00 2026