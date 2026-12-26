package App::perlc::Plugin::SetupDo;

use strict;
use warnings;

use File::Spec ();

use parent 'App::perlc::Plugin';

# Each config a Perl file, done as generated script starts, before any package
# used.  Relative to lib dir: a bare do searches @INC, not cwd.

sub on_runtime_setup {
    my $self = shift;

    for my $file ( @{ $self->config } ) {
        my $path = File::Spec->rel2abs( $file, $self->runtime->lib_path );

        if ( !-r $path || -d $path ) {
            die "--setup-do $file is not a readable file\n";
        }

        do $path;
        die "--setup-do $file failed: $@" if $@;
    }

    return;
}

1;

__END__
