#!/usr/bin/env perl
use strict;
use warnings;
use File::Spec;
use FindBin;
use Test::More;

# The cpanfile is what the installer reads. A module the code loads but the
# cpanfile does not name is not missing at build time, it is missing when the
# library is loaded on a machine where the module is not installed yet.
#
# The lists below name the runtime chain of lib/ and the modules the tests
# load, and behind every module the names the cpanfile may carry for it.
# Where module and distribution differ, the distribution counts: HTTP::Request
# and HTTP::Response come with HTTP::Message, URI::Escape comes with URI and
# Log::Any::Test comes with Log::Any. The modules of the perl core (Carp,
# Encode, Scalar::Util, ...) need no declaration.
#
# LWP::Protocol::https is not loaded by name, but without it every request
# over https fails with a 501 from the user agent.

my $cpanfile = File::Spec->catfile( $FindBin::Bin, File::Spec->updir, 'cpanfile' );

plan skip_all => 'cpanfile is not part of the distribution' unless -f $cpanfile;

# the prerequisites of the cpanfile, per phase
my %requires = ( runtime => {}, test => {} );
{
  open my $fh, '<', $cpanfile or die "cannot read $cpanfile: $!";
  my $phase = 'runtime';
  while ( my $line = <$fh> ) {
    if ( $line =~ /^\s*on\s+test\s*=>\s*sub\s*\{/ ) {
      $phase = 'test';
      next;
    }
    if ( $phase eq 'test' && $line =~ /^\s*\};/ ) {
      $phase = 'runtime';
      next;
    }
    next unless $line =~ /^\s*requires\s+'([^']+)'/;
    if ( $phase eq 'test' ) { $requires{test}{$1} = 1 }
    else                   { $requires{runtime}{$1} = 1 }
  }
  close $fh;
}

my @runtime = (
  [ 'HTTP::Request'        => qw( HTTP::Request HTTP::Message ) ],
  [ 'JSON::MaybeXS'        => qw( JSON::MaybeXS ) ],
  [ 'Log::Any'             => qw( Log::Any ) ],
  [ 'LWP::Protocol::https' => qw( LWP::Protocol::https ) ],
  [ 'LWP::UserAgent'       => qw( LWP::UserAgent ) ],
  [ 'Moo'                  => qw( Moo ) ],
  [ 'Types::Standard'      => qw( Types::Standard ) ],
  [ 'URI'                  => qw( URI ) ],
  [ 'URI::Escape'          => qw( URI::Escape URI ) ],
  [ 'namespace::clean'     => qw( namespace::clean ) ],
);

my @test = (
  [ 'HTTP::Response'   => qw( HTTP::Response HTTP::Message HTTP::Request ) ],
  [ 'JSON::MaybeXS'    => qw( JSON::MaybeXS ) ],
  [ 'LWP::UserAgent'   => qw( LWP::UserAgent ) ],
  [ 'Log::Any::Test'   => qw( Log::Any::Test Log::Any ) ],
  [ 'Moo'              => qw( Moo ) ],
  [ 'Test::Fatal'      => qw( Test::Fatal ) ],
  [ 'namespace::clean' => qw( namespace::clean ) ],
);

# a name the cpanfile accepts for a module
sub declared {
  my ( $phase, @names ) = @_;
  for my $name ( @names ) {
    return 1 if $requires{$phase}{$name};
  }
  return 0;
}

# a runtime prerequisite has to sit in the runtime phase: a name in the test
# phase alone is not installed when the distribution is applied
for my $entry ( @runtime ) {
  my ( $module, @names ) = @$entry;
  ok( declared( 'runtime', @names ), "$module is a declared prerequisite" );
}

# a test prerequisite has to sit in the test phase - the test phase carries
# what the tests need on top of the runtime chain - or in the runtime phase
# with the very module: the runtime phase is installed either way. A
# distribution that merely ships the module does not count here, so a module
# only the tests use has to be named in the test phase itself.
for my $entry ( @test ) {
  my ( $module, @names ) = @$entry;
  ok( declared( 'test', @names ) || declared( 'runtime', $module ),
      "$module is a declared prerequisite for the tests" );
}

done_testing;
