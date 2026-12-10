package Local::Script;

use 5.008001;
use strict;
use warnings;

BEGIN {
    our @EXPORT_OK = qw(
        script_fails_in_dir
    );
}

use Carp qw(confess);
use Cwd ();
use Exporter 5.57 qw(import);
use File::Spec   ();
use Test::Script ();

# Test::Script's script_fails, run from dir. Test::Script takes a script's path
# relative to the current dir, and a temp dir on another drive, as on Windows,
# has none.
sub script_fails_in_dir {
    my %args = @_;

    my $dir       = delete $args{dir}    or confess 'dir is required';
    my $script    = delete $args{script} or confess 'script is required';
    my $exit      = delete $args{exit};
    my $test_name = delete $args{test_name} or confess 'test_name is required';

    confess 'exit is required'                           if !defined $exit;
    confess "Unrecognized parameters: @{[ keys %args ]}" if keys %args;

    # Forward slashes, as Test::Script wants and Path::Tiny writes
    my $script_path = $script->relative($dir)->stringify;

    my $original_dir = Cwd::getcwd();
    chdir $dir or confess "cannot chdir to $dir: $!";

    my $script_failed = do {
        local $Test::Builder::Level = $Test::Builder::Level + 1;

        # Test::Script hands @INC to the script; a relative entry, such as an
        # older harness's blib/lib, would miss from dir
        local @INC = map { ref $_ ? $_ : File::Spec->rel2abs( $_, $original_dir ) } @INC;

        Test::Script::script_fails( $script_path, { exit => $exit }, $test_name );
    };

    chdir $original_dir or confess "cannot chdir back to $original_dir: $!";

    return $script_failed;
}

1;
