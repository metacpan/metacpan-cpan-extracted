#!/usr/bin/env perl

use strict;
use warnings;
use Test::More tests => 5;

use_ok('PDL::ML::A2A');
use_ok('PDL::ML::A2A::AgentCard');
use_ok('PDL::ML::A2A::Server');
use_ok('PDL::ML::A2A::Client');
use_ok('PDL::ML::A2A::Transport::GRPC');
