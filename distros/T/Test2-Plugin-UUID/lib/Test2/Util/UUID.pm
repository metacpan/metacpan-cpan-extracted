package Test2::Util::UUID;
use strict;
use warnings;

our $VERSION = '0.003000';

use Carp qw/croak/;
use Time::HiRes ();

my %EXPORT = (
    looks_like_uuid  => 1,
    gen_uuid         => 1,
    GEN_UUID_BACKEND => 1,
    uuid2bin         => 1,
    bin2uuid         => 1,
);

sub import {
    my $class  = shift;
    my $caller = caller;

    my %gen_params;
    my %import;

    while (my $arg = shift @_) {
        if ($EXPORT{$arg}) {
            $import{$arg}++;
            next;
        }

        if ($arg eq 'warn' || $arg eq 'backends') {
            $gen_params{$arg} = shift @_;
            next;
        }

        croak "Invalid argument '$arg'";
    }

    my $subs = $class->get_gen_uuid(%gen_params);

    for my $name (keys %import) {
        my $sub = $subs->{$name} || $class->can($name) or croak "'$name' is not available for import";

        no strict 'refs';
        *{"$caller\::$name"} = $sub;
    }

    return;
}

my %GEN_UUID_CACHE;

sub clear_cache { %GEN_UUID_CACHE = () }

sub get_gen_uuid {
    my $class  = shift;
    my %params = @_;

    my $warn     = $params{warn}     // ($ENV{TEST2_UUID_NO_WARN} ? 0                                           : 1);
    my $backends = $params{backends} // ($ENV{TEST2_UUID_BACKEND} ? [split /\s*,\s*/, $ENV{TEST2_UUID_BACKEND}] : ['UUID', 'builtin']);

    # Agent Note: _urandom is a private test seam (t/uuid7.t forces the rand()
    # fallback with it). A generator built with it is never cached.
    my $urandom = $params{_urandom};
    my $cache   = defined($urandom) ? {} : \%GEN_UUID_CACHE;

    for my $backend (@$backends) {
        return $cache->{$backend} if $cache->{$backend};

        my $meth = lc("_gen_$backend");
        $meth =~ s/::/_/g;

        croak "'$backend' is not supported" unless $class->can($meth);

        $cache->{$backend} = $class->$meth($warn, $urandom) or next;
        $cache->{$backend}->{GEN_UUID_BACKEND} = sub() { $backend };
        return $cache->{$backend};
    }

    croak "None of these UUID backends are available: " . join(', ', @$backends) . "\n";
}

my $UUID2BIN = sub { my $hex = $_[0]; $hex =~ tr/-//d; pack('H32', $hex) };
my $BIN2UUID = sub { uc(join '-', unpack('A8 A4 A4 A4 A12', unpack('H32', $_[0]))) };

# Version 7 per RFC 9562. The 74 random bits make a collision within one
# millisecond negligible, so there is no counter.
sub _gen_builtin {
    my $class = shift;
    my (undef, $urandom) = @_;
    $urandom //= '/dev/urandom';

    my $pid = 0;
    my $fh;

    my $random = sub {
        # A forked child must not reuse the parent's buffered bytes or rand() state.
        unless ($pid == $$) {
            $pid = $$;
            $fh  = undef unless open($fh, '<:raw', $urandom);
            srand() unless $fh;
        }

        return pack('C*', map { int(rand(256)) } 1 .. 10) unless $fh;

        my $got = read($fh, my $bytes, 10);
        die "Could not read from '$urandom': " . (defined($got) ? "short read" : $!) unless ($got // 0) == 10;
        return $bytes;
    };

    my $gen = sub {
        my $ms  = int(Time::HiRes::time() * 1000);
        my $hi  = int($ms / 2**32);
        my $bin = pack('nN', $hi, $ms - $hi * 2**32) . $random->();

        vec($bin, 6, 8) = 0x70 | (vec($bin, 6, 8) & 0x0F);
        vec($bin, 8, 8) = 0x80 | (vec($bin, 8, 8) & 0x3F);

        return $BIN2UUID->($bin);
    };

    return {
        gen_uuid => $gen,
        bin2uuid => $BIN2UUID,
        uuid2bin => $UUID2BIN,
    };
}

sub _gen_uuid {
    my $class = shift;
    my ($warn) = @_;

    local $@;
    return undef unless eval { require UUID; 1 };

    unless (eval { UUID->VERSION('0.35'); 1 }) {
        warn "UUID version is too old, need 0.35 or greater to avoid a fork related bug. Please upgrade the UUID module.\n"
            if $warn;

        return;
    }

    return {
        gen_uuid => sub { uc(UUID::uuid7()) },
        bin2uuid => sub { my $out; UUID::unparse($_[0], $out); uc($out) },
        uuid2bin => sub { my $out; UUID::parse($_[0], $out);   $out },
    };
}

sub _gen_data_uuid_mt {
    my $class = shift;
    my ($warn) = @_;

    local $@;
    return undef unless eval { require Data::UUID::MT; 1 };

    my $ug = Data::UUID::MT->new(version => 4);

    return {
        gen_uuid => sub { uc($ug->create_string()) },
        bin2uuid => $BIN2UUID,
        uuid2bin => $UUID2BIN,
    };
}

sub _gen_uuid_tiny {
    my $class = shift;
    my ($warn) = @_;

    local $@;

    return undef unless eval { require UUID::Tiny; 1 };

    warn "Using UUID::Tiny for uuid generation. UUID::Tiny is significantly slower than the default backends. Remove the backend list, or name 'UUID' or 'builtin' in it, to use them. If you insist on using UUID::Tiny you can set the TEST2_UUID_NO_WARN environment variable.\n"
        if $warn;

    return {
        gen_uuid => sub { uc(UUID::Tiny::create_uuid_as_string(UUID::Tiny::UUID_V4())) },
        bin2uuid => sub { uc(UUID::Tiny::uuid_to_string($_[0])) },
        uuid2bin => sub { UUID::Tiny::string_to_uuid($_[0]) },
    };
}

sub _gen_data_uuid {
    my $class = shift;
    my ($warn) = @_;

    local $@;
    return undef unless eval { require Data::UUID; 1 };

    warn "Using Data::UUID to generate UUIDs, this works, but the UUIDs will not be suitable as database keys. Remove the backend list, or name 'UUID' or 'builtin' in it, to get version 7 UUIDs. If you insist on using Data::UUID you can set the TEST2_UUID_NO_WARN environment variable.\n"
        if $warn;

    my ($UG, $UG_PID);

    my $UG_INIT = sub {
        return $UG if $UG && $UG_PID && $UG_PID == $$;

        $UG_PID = $$;
        return $UG = Data::UUID->new;
    };

    # Initialize it here in this PID to start
    $UG_INIT->();

    return {
        gen_uuid => sub { uc($UG_INIT->()->create_str()) },
        bin2uuid => sub { uc($UG_INIT->()->to_string($_[0])) },
        uuid2bin => sub { $UG_INIT->()->from_string($_[0]) },
    };
}

sub looks_like_uuid {
    my ($in) = @_;
    return $in if $in && $in =~ m/^[A-F0-9]{8}-[A-F0-9]{4}-[A-F0-9]{4}-[A-F0-9]{4}-[A-F0-9]{12}$/i;
    return undef;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Util::UUID - Utils for generating UUIDs under Test2.

=head1 DESCRIPTION

This module provides a consistent UUID source for all of Test2.

=head1 SYNOPSIS

    use Test2::Util::UUID qw/gen_uuid looks_like_uuid uuid2bin bin2uuid/;

    my $uuid = gen_uuid();

    my $bin = uuid2bin($uuid);

    my $uuid_again = bin2uuid($bin);

=head1 UNDER THE HOOD

The first available backend in the list generates the UUIDs. The default list
is C<UUID> then C<builtin>, so every UUID is version 7 and no backend module is
required. Version 7 UUIDs begin with a timestamp, so new keys sort together,
which suits database indexes.

=over 4

=item L<UUID> >= 0.35

Generates version 7 UUIDs, faster than the built-in generator. Versions before
0.35 have a fork related bug, so they are skipped with a warning.

=item builtin

The pure Perl version 7 generator in this module. It reads random bytes from
F</dev/urandom>, or uses C<rand()> when that cannot be opened.

=item L<Data::UUID::MT>

Generates version 4 UUIDs. The module is used only when a backend list names
it.

=item L<UUID::Tiny> - slow

Generates version 4 UUIDs. It is pure Perl and slower than the others, and
warns when used. The module is used only when a backend list names it.

=item L<Data::UUID> - not suited to databases

Generates version 1 UUIDs, which make poor database keys. It warns when used.
The module is used only when a backend list names it.

=back

B<NOTES:>

=over 4

=item 1.

Without F</dev/urandom>, the built-in generator calls C<srand()> the first
time it runs in each process, and every UUID it makes draws from Perl's global
C<rand()>. A sequence seeded with C<srand($seed)> is not reproducible while
UUIDs are being generated.
Perl reseeds C<rand()> in each new thread, so threads never share its state.

=back

=head2 CONTROLLING WARNINGS

=head3 AT IMPORT

    use Test2::Util::UUID 'gen_uuid', warn => 0;

Passing in C<< warn => 0 >> will disable the warnings normally issued when
using L<UUID::Tiny> or L<Data::UUID> as a backend.

=head3 THE $TEST2_UUID_NO_WARN ENV VAR

Setting the $TEST2_UUID_NO_WARN env var disables the same warnings for every
import that does not pass its own C<warn> value.

=head2 SELECTING A BACKEND

=head3 AT IMPORT

To override the order, or limit which backends are tried, list them at import:

    use Test2::Util::UUID 'gen_uuid', backends => ['UUID', 'UUID::Tiny'];

The above will try the L<UUID> module first, followed by the L<UUID::Tiny>
module. It will not try the built-in generator, L<Data::UUID::MT>, or
L<Data::UUID>.

B<Note:> You must include these import arguments anywhere you import this
module, otherwise the other imports will use the default list, resulting in
different places using different UUIDs.

=head3 THE $TEST2_UUID_BACKEND ENV VAR

Setting the $TEST2_UUID_BACKEND env var to one of the backends, or a comma
separated list will override the default list for all imports. It will B<NOT>
override imports that specify their own lists.

=head1 EXPORTS

=over 4

=item $uuid = gen_uuid()

Generate a UUID, always normalized to upper case.

=item $uuid_or_undef = looks_like_uuid($UUID)

Checks if the provided value looks like a UUID. Make sure it is defined, 36
characters long, has dashes, and only contains 0-9 a-f and dash (case
insensitive).

Returns the input value if it looks like a UUID, otherwise it returns undef.

=item $bin = uuid2bin($uuid)

Returns the 16 byte binary form of a UUID string.

=item $uuid = bin2uuid($bin)

Returns the upper case string form of a 16 byte binary UUID.

=item $name = GEN_UUID_BACKEND()

Returns the name of the backend in use, such as C<'UUID'>.

=back

=head1 SOURCE

The source code repository for Test2-Plugin-UUID can be found at
F<https://github.com/Test-More/Test2-Plugin-UUID/>.

=head1 MAINTAINERS

=over 4

=item Chad Granum E<lt>exodist@cpan.orgE<gt>

=back

=head1 AUTHORS

=over 4

=item Chad Granum E<lt>exodist@cpan.orgE<gt>

=back

=head1 COPYRIGHT

Copyright Chad Granum E<lt>exodist@cpan.orgE<gt>.

This program is free software; you can redistribute it and/or
modify it under the same terms as Perl itself.

See F<http://dev.perl.org/licenses/>

=cut
