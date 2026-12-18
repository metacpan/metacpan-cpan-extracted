package RiceMathProbe;
use strict;
use warnings;

# Given a checkout or an unpacked tarball, name what is absent so a test file can skip with the reason.
sub missing_platypus {
    return if eval { require FFI::Platypus; FFI::Platypus->VERSION(2.00); 1 };
    return 'FFI::Platypus 2.00 not installed';
}

# Given no native library, the loader throws; the message becomes the skip reason.
sub missing_library {
    my $why = missing_platypus();
    return $why if $why;
    return
        if eval { require Math::RiceMath::Quad::FFI; Math::RiceMath::Quad::FFI::find_library(); 1 };
    my $error = "$@";
    $error =~ s/\s+\z//msx;
    return "native library not present: $error";
}

1;
__END__
=head1 NAME

RiceMathProbe - Report whether the Perl binding and its native library can be used

=head1 DESCRIPTION

Test helper. Each function returns a skip reason, or nothing when the check passes.

=cut
