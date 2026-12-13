package Blog::Release::Test;
use strict;
use warnings;

# ABSTRACT: Base test package for Blog::Release

use namespace::autoclean ();
use Import::Into;

sub import {
    my $caller_level = 1;

    Test::Most->import::into($caller_level);

    my @imports = qw(
        namespace::autoclean
        Sub::Override
        Test::Mock::One
        File::Temp
        File::Slurp
        File::Path
        DateTime
        Blog::Release::Test::Util
        Blog::Release::Test::Fixtures
    );

    $_->import::into($caller_level) for @imports;
}

1;
