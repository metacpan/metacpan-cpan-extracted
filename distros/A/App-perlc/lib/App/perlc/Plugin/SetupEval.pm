package App::perlc::Plugin::SetupEval;

use strict;
use warnings;

use App::perlc::Util qw(cmd_output);

use parent 'App::perlc::Plugin';

# Each config a shell command printing Perl code.  Code evals as generated
# script starts, before any package used.  Command runs from lib dir, only then,
# never at build: checking the code would mean running it twice.

sub on_runtime_setup {
    my $self = shift;

    for my $cmd ( @{ $self->config } ) {
        my $code = eval { cmd_output( cmd => $cmd, working_dir => $self->runtime->lib_path ) };
        die "--setup-eval-cmd $@" if !defined $code;

        _eval_in_package_main($code);
        die "--setup-eval-cmd $cmd printed code that failed: $@" if $@;
    }

    return;
}

# As do FILE: no strict, warnings or lexicals of this file, package main.
# Code read from $_[0], so no lexical of its own either.
sub _eval_in_package_main {
    no strict;      ## no critic (ProhibitNoStrict) the code brings its own pragmas, as a file would
    no warnings;    ## no critic (ProhibitNoWarnings) the code brings its own pragmas, as a file would

    eval <<"END_OF_CODE";    ## no critic (ProhibitStringyEval RequireCheckingReturnValueOfEval) running the printed code is the point; caller checks $@
package main;
#line 1 "setup-eval-cmd output"
$_[0]
END_OF_CODE

    return;
}

1;

__END__
