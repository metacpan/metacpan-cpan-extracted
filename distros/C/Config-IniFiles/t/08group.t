#!/usr/bin/perl

use strict;
use warnings;

use Test::More tests => 9;

use Config::IniFiles;

use lib "./t/lib";

use Config::IniFiles::TestPaths;

my $ini = Config::IniFiles->new( -file => t_file('test.ini') );
my $members;

# Test 1
# Group members with spaces

# TEST
is_deeply(
    [ $ini->GroupMembers("group") ],
    [ "group member one", "group member two", "group member three" ],
    "Group members with spaces",
);

my $contents = <<'INI';
[web/east]
port=80
[web/west/api]
port=81
[web other]
port=82
INI

open my $fh, '<', \$contents or die $!;
my $custom = Config::IniFiles->new( -file => $fh, '-group-separator' => '/' );

# TEST
isa_ok( $custom, 'Config::IniFiles' );

# TEST
is_deeply(
    [ $custom->GroupMembers('web') ],
    [ 'web/east', 'web/west/api' ],
    'split at the first slash only'
);

# TEST
is( $custom->val( 'web/east', 'port' ), 80, 'retain full section names' );

$custom->AddSection('web/north');
$custom->DeleteSection('web/east');

# TEST
is_deeply(
    [ $custom->GroupMembers('web') ],
    [ 'web/west/api', 'web/north' ],
    'add and remove members consistently'
);

my $literal = Config::IniFiles->new( '-group-separator' => '.' );
foreach my $section ( 'db.one', 'dbXtwo', 'db.' )
{
    $literal->AddSection($section);
}

# TEST
is_deeply( [ $literal->GroupMembers('db') ],
    ['db.one'], 'a string separator is literal and needs a member' );

my $pattern = Config::IniFiles->new( '-group-separator' => qr/\s*(?:->|:)\s*/ );
foreach my $section ( 'db -> one', 'db:two', 'db three' )
{
    $pattern->AddSection($section);
}

# TEST
is_deeply(
    [ $pattern->GroupMembers('db') ],
    [ 'db -> one', 'db:two' ],
    'a compiled pattern can match multiple separators'
);

my $inherited = Config::IniFiles->new( -import => $custom );
$inherited->AddSection('web/south');

# TEST
is_deeply(
    [ $inherited->GroupMembers('web') ],
    [ 'web/west/api', 'web/north', 'web/south' ],
    'inherit the separator'
);

my $override = Config::IniFiles->new(
    -import            => $custom,
    '-group-separator' => qr/\s+/
);

# TEST
is_deeply( [ $override->GroupMembers('web') ],
    ['web other'], 'regroup imported sections when overriding the separator' );
