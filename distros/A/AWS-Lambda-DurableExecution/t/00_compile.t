use strict;
use Test::More 0.98;

use_ok $_ for qw(
    AWS::Lambda::DurableExecution
    AWS::Lambda::DurableExecution::BatchResult
    AWS::Lambda::DurableExecution::Callback
    AWS::Lambda::DurableExecution::Client
    AWS::Lambda::DurableExecution::Context
    AWS::Lambda::DurableExecution::Error
    AWS::Lambda::DurableExecution::Retry
    AWS::Lambda::DurableExecution::Serdes
    AWS::Lambda::DurableExecution::State
    AWS::Lambda::DurableExecution::Test::CloudRunner
    AWS::Lambda::DurableExecution::Test::History
    AWS::Lambda::DurableExecution::Test::LocalRunner
    AWS::Lambda::DurableExecution::Test::MemoryService
    AWS::Lambda::DurableExecution::Test::Operation
    AWS::Lambda::DurableExecution::Test::Result
);

done_testing;
