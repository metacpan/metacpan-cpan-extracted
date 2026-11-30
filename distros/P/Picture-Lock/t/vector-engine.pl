use strict;
use warnings;
use Picture::Lock;
use Crypt::Symmetric::Primitives;

# vector-engine.pl
#
# Puts a line of a vector file to the engine. A test loads it with
#
#     my $engine = do './t/vector-engine.pl' or die $@ || $!;
#
# and gets a hash of code references:
#
#     $engine->{read_file}->($path)
#         The vectors of a file, in order, each { name, kind, fields }. It dies on
#         a line that is not of the format.
#
#     $engine->{answer}->($kind, \%fields)
#         What the engine answers for those inputs, as a hash of the want keys it
#         can show. It can show less than a vector holds: it has no name for the
#         rule that refused, only the error, and some values on the way to a
#         header never leave it. So a refusal is { want => 'refused', want_error }
#         and an answer holds a kind's keys but for those.
#
#     $engine->{differences}->(\%vector_fields, \%answer)
#         A list of sentences, one for each key on which the two part. Empty when
#         the engine does what the vector says.
#
#     $engine->{primitives}
#         The engine's own hash, sealing and key derivation, in the shape a
#         reference reading takes them. Such a reading puts the pieces together
#         its own way and is held to the engine through these, so what is
#         compared is the putting together and not the pieces.
#
#     $engine->{knows}->($kind)
#
# The format of a vector file is said at the head of each one. Nothing here is
# a named sub: a do FILE is compiled into the namespace of whoever called it.

my %message = Picture::Lock::_errors();
my %name_of = reverse %message;

my $bytes = sub {
    my ($hex) = @_;
    die "vector-engine: a value of bytes is missing\n" unless defined $hex;
    return '' if $hex eq '-';
    die "vector-engine: '$hex' is not lower case hex\n" unless $hex =~ /\A(?:[0-9a-f]{2})+\z/;
    return pack 'H*', $hex;
};

my $hex = sub { length $_[0] ? unpack('H*', $_[0]) : '-' };

my $maybe_bytes = sub { defined $_[0] && $_[0] eq 'none' ? undef : $bytes->($_[0]) };

# A text value comes as itself, or as bytes under the same key with _hex on
# its end. Where a value may be left out altogether, as a stored string may,
# the word none is a value that is not there. Anywhere else it is the four
# letters, which are a good three bytes of base64.
my $text = sub {
    my ($fields, $key, $may_be_absent) = @_;
    return $bytes->($fields->{"${key}_hex"}) if exists $fields->{"${key}_hex"};
    die "vector-engine: no $key\n" unless exists $fields->{$key};
    return undef if $may_be_absent && $fields->{$key} eq 'none';
    return $fields->{$key};
};

my $pairs = sub {
    my ($spelt) = @_;
    die "vector-engine: clicks or offsets are missing\n" unless defined $spelt;
    return [] if $spelt eq '-';
    return [ map { [ split /,/, $_, -1 ] } split / /, $spelt, -1 ];
};

my $unpairs = sub { @{ $_[0] } ? join(' ', map { "$_->[0],$_->[1]" } @{ $_[0] }) : '-' };

my $limits = sub {
    my ($spelt) = @_;
    die "vector-engine: limits are missing\n" unless defined $spelt;
    return [ split /,/, $spelt, -1 ];
};

# The error a croak stands for. What the binding refuses before the engine is
# asked, a value of the wrong shape or length, is an argument that is not one.
my $error_of = sub {
    my ($said) = @_;
    $said = '' unless defined $said;
    $said =~ s/ at \S+ line \d+\.?\n\z//;
    return 'PICLOCK_E_MEMORY' if $said =~ /\A\d+ KiB of memory is needed and could not be had\z/;
    return $name_of{$said} if exists $name_of{$said};
    return 'PICLOCK_E_ARGUMENT'
        if $said =~ /\A_?[a-z_0-9]+(?: needs |: | takes )/
        || $said =~ /\A(?:clicks are an array|a click is two whole numbers|offsets are an array|an offset is two whole numbers)/;
    return "not understood ($said)";
};

my $refused = sub { { want => 'refused', want_error => $error_of->($_[0]) } };

my $offsets_in = sub {
    my ($packed, $count) = @_;
    return $unpairs->([ map { [ unpack 'VV', substr $packed, 8 * $_, 8 ] } 0 .. $count - 1 ]);
};

my %answer;

$answer{'header-build'} = sub {
    my ($f) = @_;
    my $clicks = $pairs->($f->{clicks});
    my $pass   = $maybe_bytes->($f->{passphrase});
    my $hash   = $bytes->($f->{image_hash});
    my $salt   = $bytes->($f->{salt});
    my $master = $bytes->($f->{master});
    my @cost   = (memory => $f->{m}, passes => $f->{t}, lanes => $f->{p});
    my $header = eval {
        Picture::Lock::_header_build(
            image_hash => $hash, clicks => $clicks, passphrase => $pass,
            radius => $f->{r}, width => $f->{w}, height => $f->{h}, @cost,
            limits => $limits->($f->{limits}), salt => $salt,
            nonce => $bytes->($f->{nonce}), prefix => $bytes->($f->{prefix}), master => $master,
        );
    };
    return $refused->($@) unless defined $header;
    my $count = unpack 'V', substr $header, 28, 4;
    my (undef, $encoded) = Picture::Lock::_clicks_enrol($clicks, 16777216, 16777216, $f->{r});
    my $unlock = Picture::Lock::_unlock_key(purpose => 'container', encoded => $encoded, passphrase => $pass,
        image_hash => $hash, salt => $salt, @cost);
    return {
        want         => 'ok',
        want_header  => $hex->($header),
        want_offsets => $offsets_in->(substr($header, 48, 128), $count),
        want_c       => $hex->($encoded),
        want_u       => $hex->($unlock),
        want_k       => $hex->(substr $header, 219, 32),
        want_ks      => $hex->(Picture::Lock::_stream_key($master)),
    };
};

$answer{'header-read'} = sub {
    my ($f) = @_;
    my %said = eval { Picture::Lock::_header_read($bytes->($f->{header}), limits => $limits->($f->{limits})) };
    return $refused->($@) unless %said;
    return {
        want            => 'ok',
        want_passphrase => $said{passphrase},
        want_m          => $said{memory},
        want_t          => $said{passes},
        want_p          => $said{lanes},
        want_r          => $said{radius},
        want_n          => $said{count},
        want_prefix     => $hex->($said{prefix}),
        want_affordable => $said{affordable},
    };
};

$answer{'header-open'} = sub {
    my ($f) = @_;
    my ($master, $prefix) = eval {
        Picture::Lock::_header_open($bytes->($f->{header}),
            image_hash => $bytes->($f->{image_hash}), clicks => $pairs->($f->{clicks}),
            passphrase => $maybe_bytes->($f->{passphrase}), longer => $f->{longer},
            limits => $limits->($f->{limits}));
    };
    return $refused->($@) unless defined $master;
    return { want => 'ok', want_master => $hex->($master), want_prefix => $hex->($prefix) };
};

# A rekey draws a salt and then a nonce. The vector says what the random
# source gives, and the source is put back whatever happens.
$answer{'header-rekey'} = sub {
    my ($f) = @_;
    my @args = ($bytes->($f->{header}),
        image_hash => $bytes->($f->{image_hash}), clicks => $pairs->($f->{clicks}),
        passphrase => $maybe_bytes->($f->{passphrase}), longer => $f->{longer},
        limits => $limits->($f->{limits}),
        new_image_hash => $bytes->($f->{new_image_hash}), new_clicks => $pairs->($f->{new_clicks}),
        new_passphrase => $maybe_bytes->($f->{new_passphrase}),
        radius => $f->{new_r}, width => $f->{new_w}, height => $f->{new_h},
        memory => $f->{new_m}, passes => $f->{new_t}, lanes => $f->{new_p});
    Picture::Lock::_random_script($bytes->($f->{new_salt}) . $bytes->($f->{new_nonce}));
    my $header = eval { Picture::Lock::_header_rekey(@args) };
    my $died = $@;
    my $left = Picture::Lock::_random_script_left();
    Picture::Lock::_random_fails(0);
    return $refused->($died) unless defined $header;
    return { want => 'ok', want_header => $hex->($header), drawn_all => $left == 0 ? 1 : 0 };
};

$answer{'stream-key'} = sub {
    my ($f) = @_;
    my $key = eval { Picture::Lock::_stream_key($bytes->($f->{master})) };
    return $refused->($@) unless defined $key;
    return { want => 'ok', want_ks => $hex->($key) };
};

$answer{'password-build'} = sub {
    my ($f) = @_;
    my $clicks = $pairs->($f->{clicks});
    my $hash   = $bytes->($f->{image_hash});
    my $salt   = $bytes->($f->{salt});
    my @cost   = (memory => $f->{m}, passes => $f->{t}, lanes => $f->{p});
    my $stored = eval {
        Picture::Lock::_password_build(image_hash => $hash, clicks => $clicks,
            radius => $f->{r}, width => $f->{w}, height => $f->{h}, @cost,
            limits => $limits->($f->{limits}), salt => $salt);
    };
    return $refused->($@) unless defined $stored;
    my ($offsets, $encoded) = Picture::Lock::_clicks_enrol($clicks, 16777216, 16777216, $f->{r});
    my $bound = join '', map { pack 'VV', @$_ } @$offsets;
    my $tag = Picture::Lock::_unlock_key(purpose => 'password', encoded => $encoded,
        image_hash => $hash, salt => $salt, @cost, bound => $bound);
    return {
        want         => 'ok',
        want_stored  => $stored,
        want_offsets => $unpairs->($offsets),
        want_c       => $hex->($encoded),
        want_tag     => $hex->($tag),
    };
};

$answer{'password-read'} = sub {
    my ($f) = @_;
    my %said = eval { Picture::Lock::_password_read($text->($f, 'stored', 1), limits => $limits->($f->{limits})) };
    return $refused->($@) unless %said;
    return {
        want   => 'ok',
        want_m => $said{memory},
        want_t => $said{passes},
        want_p => $said{lanes},
        want_r => $said{radius},
        want_n => $said{count},
    };
};

$answer{'password-validate'} = sub {
    my ($f) = @_;
    my $said = eval {
        Picture::Lock::_password_validate($text->($f, 'stored', 1),
            image_hash => $bytes->($f->{image_hash}), clicks => $pairs->($f->{clicks}),
            longer => $f->{longer}, limits => $limits->($f->{limits}));
    };
    return $refused->($@) unless defined $said;
    return { want => 'ok' } if $said eq $message{PICLOCK_OK};
    return $refused->($said);
};

$answer{'password-stale'} = sub {
    my ($f) = @_;
    my $stale = eval {
        Picture::Lock::_password_stale($text->($f, 'stored', 1), memory => $f->{m}, passes => $f->{t},
            limits => $limits->($f->{limits}));
    };
    return $refused->($@) unless defined $stale;
    return { want => $stale ? 1 : 0 };
};

$answer{'password-rehash'} = sub {
    my ($f) = @_;
    my @args = ($text->($f, 'stored', 1),
        image_hash => $bytes->($f->{image_hash}), clicks => $pairs->($f->{clicks}),
        longer => $f->{longer}, limits => $limits->($f->{limits}),
        memory => $f->{m}, passes => $f->{t}, lanes => $f->{p});
    Picture::Lock::_random_script($bytes->($f->{salt}));
    my ($said, $made) = eval { Picture::Lock::_password_rehash(@args) };
    my $died = $@;
    my $left = Picture::Lock::_random_script_left();
    Picture::Lock::_random_fails(0);
    return $refused->($died) unless defined $said;
    return $refused->($said) unless $said eq $message{PICLOCK_OK};
    return { want => 'ok', want_stored => $made, drawn_all => $left == 0 ? 1 : 0 };
};

$answer{'password-dummy'} = sub {
    my ($f) = @_;
    my $said = eval {
        Picture::Lock::_password_dummy(memory => $f->{m}, passes => $f->{t}, lanes => $f->{p},
            limits => $limits->($f->{limits}));
    };
    return $refused->($@) unless defined $said;
    return $refused->($said) unless $said eq $message{PICLOCK_OK};
    # The tag a dummy throws away never leaves the engine. What its derivation
    # gives for the inputs the contract names can be had by another door.
    my $tag = Picture::Lock::_unlock_key(purpose => 'password', encoded => "\0" x 60,
        image_hash => "\0" x 64, salt => "\0" x 16,
        memory => $f->{m}, passes => $f->{t}, lanes => $f->{p}, bound => "\0" x 40);
    return { want => 'ok', want_tag => $hex->($tag) };
};

$answer{'clicks-text'} = sub {
    my ($f) = @_;
    my ($count, @clicks) = eval { Picture::Lock::_clicks_parse($text->($f, 'text')) };
    return $refused->($@) unless defined $count;
    return { want => 'ok', want_count => $count, clicks_shown => $unpairs->(\@clicks) };
};

$answer{'base64'} = sub {
    my ($f) = @_;
    my $spelt = eval { Picture::Lock::_base64url_encode($bytes->($f->{bytes})) };
    return $refused->($@) unless defined $spelt;
    return { want => 'ok', want_text => $spelt };
};

$answer{'base64-decode'} = sub {
    my ($f) = @_;
    my $spelt = $text->($f, 'text');
    my $got = eval { Picture::Lock::_base64url_decode(defined $spelt ? $spelt : '', $f->{length}) };
    return { want => 'refused' } unless defined $got;
    return { want => 'ok', want_bytes => $hex->($got) };
};

# A text value of a vector, whichever way it was spelt.
my $wanted_text = sub {
    my ($fields, $key) = @_;
    return $bytes->($fields->{"${key}_hex"}) if exists $fields->{"${key}_hex"};
    return $fields->{$key};
};

my $differences = sub {
    my ($fields, $got) = @_;
    my @parted;
    my $want = $fields->{want};
    return ('the vector has no want') unless defined $want;

    # What a kind answers with a bare 1 or 0, or with ok and refused alone.
    if ($want =~ /\A[01]\z/ || $want eq 'refused') {
        push @parted, "want is $want and the engine says " . (defined $got->{want_error} ? $got->{want_error} : $got->{want})
            unless $got->{want} eq $want;
        return @parted;
    }
    if ($want ne 'ok') {
        my $error = defined $fields->{want_error} ? $fields->{want_error} : 'no error named';
        push @parted, "refused by $want as $error, and the engine "
            . ($got->{want} eq 'refused' ? "refuses as $got->{want_error}" : 'answers')
            unless $got->{want} eq 'refused' && $got->{want_error} eq $error;
        return @parted;
    }
    if ($got->{want} ne 'ok') {
        return ('the vector answers and the engine ' . (defined $got->{want_error} ? "refuses as $got->{want_error}" : "says $got->{want}"));
    }
    for my $key (sort grep { /\Awant_/ } keys %$got) {
        my $theirs = $key =~ /\Awant_(?:stored|text)\z/ ? $wanted_text->($fields, $key) : $fields->{$key};
        next unless defined $theirs;
        push @parted, "$key is $theirs and the engine has $got->{$key}" unless $theirs eq $got->{$key};
    }
    # The engine shows no more than seventeen clicks of a text: those it
    # shows are the first of the ones the vector spells.
    if (defined $got->{clicks_shown} && defined $fields->{want_clicks}) {
        my $shown = $got->{clicks_shown};
        my $theirs = $fields->{want_clicks};
        push @parted, "want_clicks is $theirs and the engine has $shown"
            unless $theirs eq $shown || ($got->{want_count} > 17 && index($theirs, "$shown ") == 0);
    }
    push @parted, 'the engine did not draw every random byte the vector gives'
        if defined $got->{drawn_all} && !$got->{drawn_all};
    return @parted;
};

my $read_file = sub {
    my ($path) = @_;
    open my $in, '<', $path or die "vector-engine: cannot read $path: $!\n";
    my (@vectors, %seen);
    while (my $line = <$in>) {
        chomp $line;
        next if $line eq '' || $line =~ /\A#/;
        my ($name, $kind, @rest) = split /\t/, $line, -1;
        die "vector-engine: $path line $.: no kind\n" unless defined $kind && length $kind;
        die "vector-engine: $path line $.: the name $name is used twice\n" if $seen{$name}++;
        my %fields;
        for my $field (@rest) {
            my ($key, $value) = split /=/, $field, 2;
            die "vector-engine: $path line $.: '$field' is not key=value\n" unless defined $value && length $key;
            die "vector-engine: $path line $.: $key is given twice\n" if exists $fields{$key};
            $fields{$key} = $value;
        }
        push @vectors, { name => $name, kind => $kind, fields => \%fields };
    }
    close $in;
    return @vectors;
};

# The engine's own primitives, as a reference reading is handed them.
my %primitives = (
    blake2b => sub {
        my (%a) = @_;
        my @with = (bytes => $a{bytes});
        push @with, key => $a{key} if defined $a{key} && length $a{key};
        push @with, personal => $a{personal} if defined $a{personal} && length $a{personal};
        return Crypt::Symmetric::Primitives::BLAKE2b->new(@with)->add(defined $a{message} ? $a{message} : '')->digest;
    },
    argon2id => sub {
        my (%a) = @_;
        my @with = (password => $a{password}, salt => $a{salt}, memory => $a{memory},
            passes => $a{passes}, lanes => $a{lanes}, bytes => $a{bytes});
        push @with, secret => $a{secret} if defined $a{secret} && length $a{secret};
        push @with, data => $a{data} if defined $a{data} && length $a{data};
        return Crypt::Symmetric::Primitives::argon2id(@with);
    },
    seal => sub {
        my ($key, $nonce, $plain, $data) = @_;
        return Crypt::Symmetric::Primitives::seal($key, $nonce, $plain, defined $data ? $data : '');
    },
    open => sub {
        my ($key, $nonce, $sealed, $data) = @_;
        return scalar eval { Crypt::Symmetric::Primitives::open_sealed($key, $nonce, $sealed, defined $data ? $data : '') };
    },
);

return {
    read_file   => $read_file,
    answer      => sub {
        my ($kind, $fields) = @_;
        die "vector-engine: no kind $kind\n" unless $answer{$kind};
        return $answer{$kind}->($fields);
    },
    differences => $differences,
    primitives  => \%primitives,
    knows       => sub { exists $answer{ $_[0] } ? 1 : 0 },
    error_of    => $error_of,
    messages    => \%message,
};
