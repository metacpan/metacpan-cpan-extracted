use strict;
use warnings;
use utf8;
use File::Spec;
use open IO => ':utf8', ':std';
use Data::Dumper;
$Data::Dumper::Sortkeys = 1;

use lib 't/runner';
use Runner qw(get_path);

my($script, $module) = ('optex', 'App::optex');

my $script_path = get_path($script, $module) or die Dumper \%INC;

# Add ansicolumn script directory to PATH for child processes
if (my $ac_path = get_path('ansicolumn', 'App::ansicolumn')) {
    my($vol, $dir, $file) = File::Spec->splitpath($ac_path);
    my $ac_dir = File::Spec->catpath($vol, $dir, '');
    $ENV{PATH} = "$ac_dir:$ENV{PATH}";
}

sub optex {
    Runner->new($script_path, @_);
}

sub run {
    optex(@_)->run;
}

# Run optex with stdout and stderr apart: an object of status, stdout
# and stderr.  The arguments are as those of run().
sub run_apart {
    require File::Temp;
    require Text::ParseWords;
    my @args = @_ == 1 ? Text::ParseWords::shellwords($_[0]) : @_;
    my $err = File::Temp->new;
    my $pid = open(my $fh, '-|') // die "open: $!\n";
    if ($pid == 0) {
        open STDERR, '>', $err->filename or die "open: $!\n";
        open STDIN, '<', '/dev/null';
        exec $^X, '-I' . File::Spec->rel2abs('lib'), $script_path, @args;
        exit 1;
    }
    binmode $fh, ':encoding(utf8)';
    my $out = do { local $/; <$fh> } // '';
    close $fh;
    my $status = $? >> 8;
    open my $efh, '<:encoding(utf8)', $err->filename or die;
    my $errout = do { local $/; <$efh> } // '';
    bless { status => $status, stdout => $out, stderr => $errout }, 'Apart';
}

package Apart {
    sub status { $_[0]{status} }
    sub stdout { $_[0]{stdout} }
    sub stderr { $_[0]{stderr} }
}

1;
