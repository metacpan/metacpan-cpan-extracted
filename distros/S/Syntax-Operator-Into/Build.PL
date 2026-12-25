use v5;
use strict;
use warnings;

use Module::Build;
use XS::Parse::Infix::Builder;
use XS::Parse::Keyword::Builder;

my $build = Module::Build->new(
   module_name => "Syntax::Operator::Into",
   test_requires => {
      'Test2::V0' => 0,
   },
   configure_requires => {
      'Module::Build' => '0.4004', # test_requires
      'XS::Parse::Infix::Builder' => '0.51',
      'XS::Parse::Keyword::Builder' => '0.51',
   },
   requires => {
      'perl' => '5.038',
      'XS::Parse::Infix' => '0.51',
      'XS::Parse::Keyword' => '0.51',
   },
   license => 'perl',
   create_license => 1,
   create_readme  => 1,
   meta_merge => {
      resources => {
         x_IRC => "irc://irc.perl.org/#io-async",
      },
   },

   extra_compiler_flags => [qw( -I. -Ihax )],
);

XS::Parse::Infix::Builder->extend_module_build( $build );
XS::Parse::Keyword::Builder->extend_module_build( $build );

$build->create_build_script;
