package App::perlc::Plugin::UseStrict;

use strict;
use warnings;

use Cwd ();

use parent 'App::perlc::Plugin';

# Warn about each package used without use strict, recording each file that
# calls strict::import

# Wrap strict::import before any package used
sub on_runtime_setup {
    my $self = shift;

    # Files that called strict::import, keyed by %INC path
    $self->{has_strict} = {};

    # %INC keys of lib dir modules loaded before on_runtime_setup: called
    # strict::import before it was wrapped, so can't be checked
    $self->{preloaded} = {};

    $self->save_preloaded();

    my $old_strict = \&strict::import;
    my $has_strict = $self->{has_strict};

    no warnings 'redefine';

    *strict::import = sub {
        my ( $pkg, $file, $line ) = caller;

        $has_strict->{$file} = 1;

        goto &$old_strict;
    };

    return;
}

sub save_preloaded {
    my $self = shift;

    # Trailing "/", so lib dir /x/lib doesn't take in /x/library
    my $lib_dir_prefix = $self->runtime->lib_path . '/';

    for my $file ( keys %INC ) {
        my $inc_path = $INC{$file};

        # Skip fakes and @INC hooks: not files on disk
        next if !defined $inc_path || ref $inc_path || !-f $inc_path;

        if ( index( Cwd::abs_path($inc_path), $lib_dir_prefix ) == 0 ) {
            $self->{preloaded}{$file} = 1;
        }
    }

    return;
}

sub on_runtime_postprocess_use {
    my ( $self, $file_being_checked ) = @_;

    my $file = $file_being_checked->file;

    if ( !$self->{has_strict}{ $INC{$file} } && !$self->{preloaded}{$file} ) {
        print STDERR "        warning: no strict in @{[ $file_being_checked->pkg ]}\n";
    }

    return;
}

1;

__END__
