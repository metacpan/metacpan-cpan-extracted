requires 'Alien::Base' => '2.00';

on configure => sub {
  requires 'Alien::Build'    => '2.00';
  requires 'Alien::Build::MM' => '2.00';
  requires 'Path::Tiny';
  requires 'Capture::Tiny';
  requires 'ExtUtils::CBuilder';
};

on build => sub {
  requires 'Alien::Build'    => '2.00';
  requires 'Alien::Build::MM' => '2.00';
};

on test => sub {
  requires 'Test2::V0'   => 0;
  requires 'Test::Alien' => 0;
  requires 'version'     => '0.77';
  requires 'Capture::Tiny';
  requires 'ExtUtils::CBuilder';
};
