use strict;
use warnings;

on configure => sub {
  requires 'CPAN::Meta'                    => '0';
  requires 'ExtUtils::MakeMaker'           => '6.76';    # Offers the RECURSIVE_TEST_FILES, NO_PERLLOCAL features
  requires 'ExtUtils::MakeMaker::CPANfile' => '0.10';    # Needs at least ExtUtils::MakeMaker 6.52
  requires 'File::Basename'                => '0';
  requires 'File::Spec::Functions'         => '0';
  requires 'Module::Load'                  => '0.40';    # Use by Module::Load::Conditional::can_load() under the hood
  requires 'Module::Load::Conditional'     => '0';
  requires 'Module::Loaded'                => '0';
  requires 'strict'                        => '0';
  requires 'warnings'                      => '0'
};

on runtime => sub {
  requires 'Carp'        => '1.32';                      # Don't vivify @CARP_NOT and @ISA in caller's namespace
                                                         # https://github.com/jeffreykegler/Marpa--R2/issues/297
                                                         # Question: Too many dependencies?
  requires 'Marpa::R2'   => '0';
  requires 'URI::Escape' => '0';
  requires 'constant'    => '0';
  requires 'perl'        => '5.010000';
  requires 'strict'      => '0';
  requires 'subs'        => '0';
  requires 'warnings'    => '0'
};

on test => sub {
  requires 'Config'                         => '0';
  requires 'JSON::PP'                       => '0';
  requires 'Test::API'                      => '0';
  requires 'Test2::Require::ReleaseTesting' => '0';
  requires 'Test2::Tools::Explain'          => '0';
  requires 'Test2::V1'                      => '0'
}
