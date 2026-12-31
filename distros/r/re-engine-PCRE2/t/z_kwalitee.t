# -*- perl -*-
use strict;
use warnings;
use Test::More;
use Config;

plan skip_all => 'requires Test::More 0.88'
  if Test::More->VERSION < 0.88;
plan skip_all => 'No RELEASE_TESTING'
  unless -d '.git' || $ENV{RELEASE_TESTING};

# Missing XS dependencies are usually not caught by EUMM
# And they are usually only XS-loaded by the importer, not require.
# But even the most basic deps are missing mostly.
# Class::XSAccessor 1.20 setters return undef for TEMP args (RT #184305,
# fixed in 1.21), which breaks File::Find::Object and thus all file checks.
for (qw( Class::XSAccessor Text::CSV_XS List::MoreUtils Algorithm::Diff )) {
  eval "use $_;";
  plan skip_all => "$_ required for Test::Kwalitee"
    if $@;
}
plan skip_all => 'Class::XSAccessor 1.20 is broken (RT #184305)'
  if $Class::XSAccessor::VERSION eq '1.20';

eval "require Test::Kwalitee;";
plan skip_all => "Test::Kwalitee required"
  if $@;

#plan skip_all => 'Test::Kwalitee fails with clang -faddress-sanitizer'
#  if $Config{ccflags} =~ /-faddress-sanitizer/;

Test::Kwalitee->import; #( tests => [ qw( -use_strict ) ] );
