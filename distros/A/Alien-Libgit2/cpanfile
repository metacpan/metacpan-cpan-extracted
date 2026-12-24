requires 'perl', '5.020';
requires 'Alien::Base' => '2.00';
requires 'parent';

on configure => sub {
  requires 'Alien::Build'    => '2.00';
  requires 'Alien::Build::MM' => '2.00';
  requires 'Path::Tiny';
};

on build => sub {
  requires 'Alien::Build'    => '2.00';
  requires 'Alien::Build::MM' => '2.00';
  requires 'Path::Tiny';
};

on test => sub {
  requires 'ExtUtils::CBuilder';
  requires 'File::Basename';
  requires 'File::Copy';
  requires 'File::Find';
  requires 'File::Spec';
  requires 'File::Temp';
  requires 'FFI::Platypus' => '2.00';
  requires 'Test2::V0'     => 0;
  requires 'Test::Alien'   => 0;
  requires 'Test::More';
  # t/03-pc-quotes.t skips without it.
  recommends 'PkgConfig';
};
