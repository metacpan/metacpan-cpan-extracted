#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Image::Pixels ();

# Nothing is put in a caller's namespace unless it is asked for. Each of the
# nine functions can be asked for by name, and :all asks for the nine.

my @public = qw(decode decode_file info metadata metadata_file exif exif_turned encode encode_file);

{
    no warnings 'once';
    is_deeply([ sort @Image::Pixels::EXPORT_OK ], [ sort @public ], 'nine names may be asked for');
    is_deeply([@Image::Pixels::EXPORT], [], 'and none comes unasked');
    is_deeply([ sort keys %Image::Pixels::EXPORT_TAGS ], ['all'], 'there is one tag');
    is_deeply([ sort @{ $Image::Pixels::EXPORT_TAGS{all} } ], [ sort @public ], 'which is the nine');
}

sub eval_said { my ($code) = @_; return eval { $code->(); 1 } ? '' : $@ }

my $nth = 0;
sub asked {
    my ($asks) = @_;
    my $package = 'Image::Pixels::Asker' . ++$nth;
    my $lived = eval "package $package; use Image::Pixels $asks; 1";
    my $why = $@;
    no strict 'refs';
    return ($lived, $why, $package, [ grep { defined &{"${package}::$_"} } @public, qw(_inflate _errors _allocator_hook) ]);
}

my @cases = (
    [ '',                              [],                         'nothing asked for' ],
    [ '()',                            [],                         'an empty list' ],
    [ 'qw(decode)',                    ['decode'],                 'decode' ],
    [ 'qw(decode_file)',               ['decode_file'],            'decode_file' ],
    [ 'qw(info)',                      ['info'],                   'info' ],
    [ 'qw(decode info)',               [qw(decode info)],          'two of them' ],
    [ 'qw(info decode_file decode)',   [qw(decode decode_file info)], 'the three that read, in any order' ],
    [ 'qw(encode)',                    ['encode'],                 'encode' ],
    [ 'qw(encode_file)',               ['encode_file'],            'encode_file' ],
    [ 'qw(metadata)',                  ['metadata'],               'metadata' ],
    [ 'qw(metadata_file)',             ['metadata_file'],          'metadata_file' ],
    [ 'qw(exif)',                      ['exif'],                   'exif' ],
    [ 'qw(exif_turned)',               ['exif_turned'],            'exif_turned' ],
    [ 'qw(encode_file metadata exif_turned info encode exif metadata_file decode_file decode)', \@public, 'the nine by name, in any order' ],
    [ 'qw(:all)',                      \@public,                   ':all' ],
    [ 'qw(:all decode)',               \@public,                   ':all and one of them again' ],
    [ 'qw(:all !info)',                [qw(decode decode_file metadata metadata_file exif exif_turned encode encode_file)], ':all with one name left out' ],
    [ 'qw(/^decode/)',                 [qw(decode decode_file)],   'a pattern' ],
    [ 'qw(/^meta/)',                   [qw(metadata metadata_file)], 'and another' ],
    [ 'qw(0.01 info)',                 ['info'],                   'a version that this is, and a name' ],
);
for my $case (@cases) {
    my ($asks, $wants, $what) = @$case;
    my ($lived, $why, $package, $got) = asked($asks);
    ok($lived, "$what can be asked for") or diag $why;
    is_deeply($got, $wants, 'and brings ' . (@$wants ? join(', ', @$wants) : 'nothing') . ' and no more');
    no strict 'refs';
    my @other = grep { \&{"${package}::$_"} != \&{"Image::Pixels::$_"} } @$got;
    is_deeply(\@other, [], 'each of them the function itself and no copy of it');
}

for my $name (qw(_inflate _errors _allocator_hook _pixels pixels meta nothing_like_it)) {
    my ($lived, $why, $package, $got) = asked("qw($name)");
    ok(!$lived, "$name cannot be asked for");
    like($why, qr/\A"\Q$name\E" is not exported by the Image::Pixels module/, 'and the refusal names it');
    is_deeply($got, [], 'and brings nothing');
}

{
    my ($lived, $why, $package, $got) = asked('qw(decode nothing_like_it)');
    ok(!$lived, 'one name that can be asked for beside one that cannot is refused');
    like($why, qr/"nothing_like_it" is not exported by the Image::Pixels module/, 'for the one that cannot');
}

{
    my ($lived, $why, $package, $got) = asked('qw(99 info)');
    ok(!$lived, 'a version above this one is refused');
    like($why, qr/\AImage::Pixels version 99 required--this is only version \Q$Image::Pixels::VERSION\E /, 'in the words perl has for that');
    is_deeply($got, [], 'and brings nothing');
}

# What was asked for is called as any function is.
{
    package Image::Pixels::Caller;
    use Image::Pixels qw(:all);

    my $path = 't/data/smoke/smoke.png';
    open my $in, '<:raw', $path or die "cannot read $path: $!";
    my $bytes = do { local $/; <$in> };
    close $in;

    my $about   = info($bytes);
    my $picture = decode($bytes);
    my $again   = decode_file($path, most => 15);
    main::is(join(' ', @{$about}{qw(format width height turned)}), 'png 5 3 0', 'info, asked for, tells of a small picture');
    main::is(join(' ', @{$picture}{qw(format width height)}, length $picture->{rgba}), 'png 5 3 60', 'decode draws it');
    main::is_deeply($again, $picture, 'and decode_file draws the same from its file');

    my $png = encode($picture, format => 'png');
    main::is_deeply(decode($png), $picture, 'encode, asked for, writes it as a PNG that is drawn as the same picture');
    main::is(main::eval_said(sub { encode_file('t/no-such-directory/a.png', $picture) }) =~ /\Acannot write t\/no-such-directory\/a\.png: / ? 'said so' : 'said nothing',
        'said so', 'and encode_file, asked for, is the function that writes a file');

    main::is_deeply(metadata($bytes), {}, 'metadata, asked for, finds that the small picture says nothing beside its pixels');
    main::is_deeply(metadata_file('t/data/meta/gif-comments.gif'), { text => [ { keyword => 'Comment', text => 'the first comment' }, { keyword => 'Comment', text => 'and a second' } ] },
        'and metadata_file, asked for, reads what a file does say');
    my $block = metadata_file('t/data/meta/jpeg-exif.jpg')->{exif};
    main::is(exif($block)->{orientation}, 6, 'exif, asked for, reads how a picture is to be turned out of its Exif block');
    main::is(exif(exif_turned($block, 1))->{orientation}, 1, 'and exif_turned, asked for, gives a block that says another way');
}

ok(!(grep { defined &{"main::$_"} } @public),
    'and this file, which asked for nothing, was given nothing');

done_testing;
