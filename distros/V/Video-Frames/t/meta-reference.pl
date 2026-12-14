use 5.010;
use strict;
use warnings;

# The tables and the order of metadata made a second time, in Perl, from
# the words of the contract.

package MetaReference;

our (@TEXT, @NUMBER, @HEAD, %KIND, %TYPE);

BEGIN {
    @TEXT = (
        [ title => "\xA9nam" ], [ artist => "\xA9ART" ], [ album_artist => 'aART' ], [ album => "\xA9alb" ],
        [ comment => "\xA9cmt" ], [ date => "\xA9day" ], [ genre => "\xA9gen" ], [ composer => "\xA9wrt" ],
        [ tool => "\xA9too" ], [ copyright => 'cprt' ], [ synopsis => 'ldes' ], [ keywords => 'keyw' ],
        [ grouping => "\xA9grp" ], [ lyrics => "\xA9lyr" ], [ show => 'tvsh' ], [ episode_id => 'tven' ],
        [ network => 'tvnn' ], [ sort_title => 'sonm' ], [ sort_artist => 'soar' ], [ sort_album => 'soal' ],
        [ description => 'desc' ],
    );
    @NUMBER = (
        [ season => 'tvsn', 4, 0xFFFFFFFF ], [ episode => 'tves', 4, 0xFFFFFFFF ], [ tempo => 'tmpo', 2, 65535 ],
        [ compilation => 'cpil', 1, 1 ], [ media_kind => 'stik', 1, 255 ], [ track => 'trkn', 8, 65535 ], [ disc => 'disk', 6, 65535 ],
    );
    @HEAD = qw(made changed language track_name rotation);
    %KIND = (TAG => 1, CODE => 2, OWN => 3, KEY => 4, HEAD => 5, XMP => 6, CHAPTER => 7);
    %TYPE = (BYTES => 0, TEXT => 1, UTF16 => 2, JPEG => 13, PNG => 14, NUMBER => 21, PAIR => 0x01000000, NONE => 0x02000000);
}

sub heads { @HEAD }

# Every tag in the order a file has it: [name, code, form, width].
sub tags {
    return ((map { [ @$_[ 0, 1 ], 0, 0 ] } @TEXT),
            (map { [ @$_[ 0, 1 ], ($_->[0] eq 'track' || $_->[0] eq 'disc' ? 2 : 1), $_->[2] ] } @NUMBER),
            [ cover => 'covr', 3, 0 ]);
}

sub text    { my ($name, $text) = @_; return { kind => $KIND{TAG}, type => $TYPE{TEXT}, name => $name, bytes => $text } }
sub number  { my ($name, $n) = @_; return { kind => $KIND{TAG}, type => $TYPE{NUMBER}, name => $name, number => $n } }
sub pair    { my ($name, $n, $of) = @_; return { kind => $KIND{TAG}, type => $TYPE{PAIR}, name => $name, number => $n, second => $of } }
sub cover   { my ($bytes) = @_; return { kind => $KIND{TAG}, type => $TYPE{BYTES}, name => 'cover', bytes => $bytes } }
sub code    { my ($code, $type, $bytes) = @_; return { kind => $KIND{CODE}, type => $type, name => $code, bytes => $bytes } }
sub own     { my ($space, $name, $text) = @_; return { kind => $KIND{OWN}, type => $TYPE{TEXT}, space => $space, name => $name, bytes => $text } }
sub key     { my ($name, $text, $type) = @_; return { kind => $KIND{KEY}, type => $type // $TYPE{TEXT}, name => $name, bytes => $text } }
sub head    { my ($name, $value) = @_; return $name eq 'language' || $name eq 'track_name'
                  ? { kind => $KIND{HEAD}, type => $TYPE{TEXT}, name => $name, bytes => $value }
                  : { kind => $KIND{HEAD}, type => $TYPE{NUMBER}, name => $name, number => $value } }
sub xmp     { my ($bytes) = @_; return { kind => $KIND{XMP}, type => $TYPE{BYTES}, bytes => $bytes } }
sub chapter { my ($frame, $title, $second) = @_; return { kind => $KIND{CHAPTER}, type => $TYPE{TEXT}, bytes => $title, number => $frame, second => $second // 0 } }
sub none    { my ($item) = @_; return { %$item, type => $TYPE{NONE} } }

# A small PNG and a small JPEG, as far as their first bytes go.
sub png  { "\x89PNG\r\n\x1A\n" . ($_[0] // 'picture') }
sub jpeg { "\xFF\xD8\xFF\xE0" . ($_[0] // 'picture') }

# The places of a list's items in the order a file has them.
sub ordered {
    my (@items) = @_;
    my %tag = do { my $n = 0; map { $_->[0] => $n++ } tags() };
    my %head = do { my $n = 0; map { $_ => $n++ } @HEAD };
    my $key = sub {
        my ($item) = @_;
        my $kind = $item->{kind};
        return [ $tag{ $item->{name} }, '' ] if $kind == $KIND{TAG};
        return [ 0, $item->{space} . "\0" . $item->{name} ] if $kind == $KIND{OWN};
        return [ 0, $item->{name} ] if $kind == $KIND{KEY};
        return [ $head{ $item->{name} }, '' ] if $kind == $KIND{HEAD};
        return [ $item->{number} / ($item->{second} || 1), '' ] if $kind == $KIND{CHAPTER};
        return [ 0, '' ];
    };
    my @keys = map { $key->($_) } @items;
    return sort {
        $items[$a]{kind} <=> $items[$b]{kind} || $keys[$a][0] <=> $keys[$b][0] || $keys[$a][1] cmp $keys[$b][1] || $a <=> $b
    } 0 .. $#items;
}

# The tags of a list as a file is to hold them, by B7 to B10: in order,
# each its code and its values, the covers together in one.
sub ilst {
    my (@items) = @_;
    my %row = map { $_->[0] => $_ } tags();
    my @out;
    for my $i (ordered(@items)) {
        my $item = $items[$i];
        if ($item->{kind} == $KIND{TAG}) {
            my ($name, $code, $form, $width) = @{ $row{ $item->{name} } };
            if ($form == 3) {
                my $type = $item->{bytes} =~ /\A\xFF\xD8\xFF/ ? 13 : 14;
                push @out, { code => 'covr', data => [], mean => undef, name => undef } unless @out && $out[-1]{code} eq 'covr';
                push @{ $out[-1]{data} }, [ $type, 0, $item->{bytes} ];
            } elsif ($form == 0) {
                push @out, { code => $code, data => [ [ 1, 0, $item->{bytes} ] ], mean => undef, name => undef };
            } elsif ($form == 1) {
                push @out, { code => $code, data => [ [ 21, 0, substr pack('N', $item->{number}), 4 - $width ] ], mean => undef, name => undef };
            } else {
                my $value = pack 'n n n', 0, $item->{number}, $item->{second};
                $value .= "\0\0" if $width == 8;
                push @out, { code => $code, data => [ [ 0, 0, $value ] ], mean => undef, name => undef };
            }
        } elsif ($item->{kind} == $KIND{CODE}) {
            push @out, { code => $item->{name}, data => [ [ $item->{type}, 0, $item->{bytes} ] ], mean => undef, name => undef };
        } elsif ($item->{kind} == $KIND{OWN}) {
            push @out, { code => '----', data => [ [ 1, 0, $item->{bytes} ] ], mean => $item->{space}, name => $item->{name} };
        }
    }
    return @out;
}

# The keys of a list as a file is to hold them, by B16: the names in
# order, each under mdta, and each value under the number of its key.
sub keys_of {
    my (@items) = @_;
    my @keys = map { $items[$_] } grep { $items[$_]{kind} == $KIND{KEY} } ordered(@items);
    my $n = 0;
    return ([ map { [ 'mdta', $_->{name} ] } @keys ], [ map { [ ++$n, $_->{type}, 0, $_->{bytes} ] } @keys ]);
}

# The chapters of a list as a file is to hold them, for a video of a count
# of frames at a rate: for the list of udta each start in units of 100
# nanoseconds and its title, and for the track each title and how long it
# lasts in ticks of the rate's upper number. Made with whole numbers of
# any size.
sub chapters_of {
    my ($frames, $upper, $lower, @items) = @_;
    require Math::BigInt;
    my @chapters = map { $items[$_] } grep { $items[$_]{kind} == $KIND{CHAPTER} } ordered(@items);
    my @list = map { [ Math::BigInt->new($_->{number})->bmul($lower)->bmul(10_000_000)->bdiv($upper)->numify, $_->{bytes} ] } @chapters;
    my @starts = map { $_->{number} * $lower } @chapters;
    my @lasts = map { ($_ < $#starts ? $starts[ $_ + 1 ] : $frames * $lower) - $starts[$_] } 0 .. $#starts;
    return (\@list, [ map { $_->{bytes} } @chapters ], \@lasts);
}

1;
