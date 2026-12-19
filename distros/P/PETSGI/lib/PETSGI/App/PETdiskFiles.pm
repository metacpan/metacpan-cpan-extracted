package PETSGI::App::PETdiskFiles;
use strict;
use warnings;
use parent 'PETSGI::App::Files';
use File::Spec;
use PETSGI::Response;

# Flat network drive, with a deliberately limited public file alphabet.
# The hosting administrator owns the root and controls any writable use.
sub call {
    my ($s,$r)=@_;
    my $op=$r->operation;
    return PETSGI::Response->error(405) if $op eq 'METHOD_NOT_ALLOWED';
    return PETSGI::Response->error(400) if $op eq 'BAD_REQUEST';
    if ($op eq 'DIRECTORY') {
        return PETSGI::Response->error(400) unless ($r->path//'') =~ /\A\/?\z/;
        return $s->SUPER::call($r);
    }
    my $name=$r->resource//'';
    if (uc($name) eq 'TIME' && $op =~ /\A(?:STAT|READ)\z/) {
        return $s->SUPER::call($r);
    }
    return PETSGI::Response->error(400) unless
        $name =~ /\A[A-Za-z0-9][A-Za-z0-9 _.-]{0,63}\.(?:prg|seq|d64)\z/i;
    if ($op =~ /\A(?:CREATE|APPEND|UPDATE)\z/) {
        return PETSGI::Response->error(405) if $s->read_only || $r->method ne 'PUT';
    } elsif ($op !~ /\A(?:STAT|READ)\z/) {
        return PETSGI::Response->error(405);
    }
    {
        # Resolve case-insensitive existing files and reject symlinks.
        # The dedicated directory must be controlled by the administrator.
        my $path=$s->_find_existing($name);
        opendir my $dh,$s->root or return PETSGI::Response->error(500);
        my @matching=grep {lc($_) eq lc($name)} readdir $dh;
        closedir $dh;
        return PETSGI::Response->error(400) if @matching>1;
        if (@matching) {
            my $candidate=File::Spec->catfile($s->root,$matching[0]);
            return PETSGI::Response->error(400) if -l $candidate || !-f $candidate || !defined $path;
            $r=$r->clone_with(resource=>$matching[0]);
        }
    }
    return $s->SUPER::call($r);
}
sub _entry_allowed {
    my ($s,$name,$path)=@_;
    return 0 unless $name =~ /\A[A-Za-z0-9][A-Za-z0-9 _.-]{0,63}\.(?:prg|seq|d64)\z/i;
    return 0 if -l $path || !-f $path;
    return $s->SUPER::_entry_allowed($name,$path);
}
1;
