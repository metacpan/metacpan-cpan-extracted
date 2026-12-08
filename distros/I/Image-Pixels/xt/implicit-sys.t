#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Config;
use File::Spec;
use File::Temp ();

# What a consumer on Windows would meet, tried here without one.
#
# A perl built with PERL_IMPLICIT_SYS, which nearly every perl for Windows
# is, has XSUB.h make macros of well over a hundred ordinary names: open,
# close, read, write, malloc and free among them. A member of the table with
# one of those names compiles where it is declared and breaks where it is
# called, since `table->free(x)` puts the name in front of a bracket, which is
# where such a macro is taken up. So a header can build everywhere and its
# consumers nowhere.
#
# Three things are held. No member of the table has a name from that list,
# which is read out of this perl's own XSUB.h. The header, and every call the
# consumer of t/abi-consumer makes, compile with every one of those names
# live as a macro that would spoil any call it was taken up in. And the same
# macros do spoil a call written the wrong way, so that the second of those
# is known to be a test.

my $core   = File::Spec->catdir($Config{archlibexp}, 'CORE');
my $xsub   = File::Spec->catfile($core, 'XSUB.h');
my $header = File::Spec->catfile('include', 'imgpix_abi.h');
plan skip_all => "run from the dist's own directory: no $header" unless -f $header;
plan skip_all => "no perl headers at $core" unless -f $xsub && -f File::Spec->catfile($core, 'perl.h');

sub slurp {
    my ($path) = @_;
    open my $in, '<', $path or die "cannot read $path: $!";
    local $/;
    my $text = <$in>;
    close $in;
    return $text // '';
}

# ---- the names --------------------------------------------------------------- #

my ($block) = slurp($xsub) =~ /^#if defined\(PERL_IMPLICIT_SYS\) && !defined\(PERL_CORE\)\n(.*?)^#endif\s+\/\* PERL_IMPLICIT_SYS && !PERL_CORE \*\//ms;
plan skip_all => 'XSUB.h of this perl is not laid out as the one this was written against' unless defined $block;

my @taken = $block =~ /^#\s*define\s+(\w+)\b/mg;
my %taken = map { $_ => 1 } @taken;
cmp_ok(scalar @taken, '>=', 100, 'XSUB.h makes macros of ' . scalar(@taken) . ' names where a perl keeps a system of its own');
ok($taken{free} && $taken{malloc} && $taken{open} && $taken{close} && $taken{read} && $taken{write},
    'free, malloc, open, close, read and write among them');

my $text = slurp($header);
my ($table) = $text =~ /^typedef struct imgpix_abi \{\n(.*?)^\} imgpix_abi;/ms;
ok(defined $table, 'the table is declared in the header') or BAIL_OUT('no table in the header');
(my $bare = $table) =~ s{/\*.*?\*/}{}gs;
my @members = $bare =~ /\(\*(\w+)\)\(/g;
is(scalar @members, 17, q{it has seventeen members that are called});
is_deeply([ grep { $taken{$_} } @members ], [], 'and none of them has a name that XSUB.h makes a macro of')
    or diag 'write the call as (table->member)(...) and rename the member: a consumer that forgets the brackets cannot be built on Windows';
my @fields = $bare =~ /\b(\w+)\s*;/g;
my @structures = $text =~ /^typedef struct \{(.*?)\} imgpix_abi_\w+;/msg;
is(scalar @structures, 7, q{the header has seven structures beside the table});
my @in_structures;
for my $structure (@structures) {
    # What is said beside a member is no name of one, and a member that is
    # several bytes in a row is named before its count.
    $structure =~ s{/\*.*?\*/}{}gs;
    push @in_structures, $structure =~ /\b([A-Za-z_]\w*)\s*(?:\[\d+\])?\s*[,;]/g;
}
is(scalar @in_structures, 57, q{with fifty-seven members between them});
is_deeply([ grep { $taken{$_} } @fields, @in_structures ], [], 'nor has anything else that the header gives a name to');

# ---- every call, with the names live ----------------------------------------- #

plan skip_all => 'no compiler recorded in Config' unless $Config{cc};

# A macro in the place of each name that takes anything in brackets after it
# and leaves a word no structure has for a member. Where one is taken up in a
# call through the table, the call does not compile. The names that are data
# and not functions are left alone: nothing is called through them.
my %data = map { $_ => 1 } qw(stdin stdout stderr stdoutf fd_set);
my $live = join '', map { "#undef $_\n#define $_(...) imgpix_was_taken_up_as_$_\n" } grep { !$data{$_} } sort keys %taken;

my $dir = File::Temp::tempdir(CLEANUP => 1);

# The consumer's own calls, as the compiler will see them: its .xs turned
# into C the way a build turns it.
my $consumer = '';
{
    my $xs = File::Spec->catfile('t', 'abi-consumer', 'ImgpixConsumer.xs');
    my $made = File::Spec->catfile($dir, 'ImgpixConsumer.c');
    if (-f $xs && eval { require ExtUtils::ParseXS; 1 }) {
        my $typemap = File::Spec->catfile($Config{privlibexp}, 'ExtUtils', 'typemap');
        my $lived = eval {
            ExtUtils::ParseXS->new->process_file(filename => $xs, output => $made, typemap => $typemap, prototypes => 0);
            1;
        };
        $consumer = slurp($made) if $lived && -s $made;
    }
}

sub compiled {
    my ($name, $body) = @_;
    my $c = File::Spec->catfile($dir, "$name.c");
    my $o = File::Spec->catfile($dir, $name . ($Config{obj_ext} || '.o'));
    open my $out, '>', $c or die "cannot write $c: $!";
    print {$out} $body;
    close $out or die "cannot write $c: $!";
    my $command = join ' ', $Config{cc}, $Config{ccflags} || (), '-c', '-I.', '-Iinclude', qq{-I"$core"}, '-o', qq{"$o"}, qq{"$c"};
    my $log = `$command 2>&1`;
    return ($? == 0, "$command\n\n$log");
}

my $head = <<'C';
#define PERL_NO_GET_CONTEXT
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"

C

my $calls = <<'C';
#include "imgpix_abi.h"

/* Every member, called as the header says to call it. */
static int every_member(const imgpix_abi *table, const uint8_t *bytes, size_t len, uint8_t *room)
{
    imgpix_abi_pixels shown;
    imgpix_abi_info about;
    imgpix_abi_bytes made;
    imgpix_abi_how how = { sizeof how, IMGPIX_ABI_PNG };
    imgpix_abi_meta said;
    imgpix_abi_exif read;
    int why = 0, found = 0, code;

    code  = (table->decode)(bytes, len, IMGPIX_ABI_MOST, &shown);
    (table->free_pixels)(&shown);
    code += (table->decode_file)("a path", IMGPIX_ABI_MOST, &shown, &why);
    (table->free_pixels)(&shown);
    code += (table->info)(bytes, len, &about);
    code += (table->inflate)(bytes, len, room, 3);
    code += (table->format_name)(about.format) != NULL;
    code += (table->error_message)(code) != NULL;
    code += (table->encode)(bytes, 1, 1, &how, &made);
    (table->free_bytes)(&made);
    code += (table->encode_file)("a path", bytes, 1, 1, &how, &why);
    code += (table->meta)(bytes, len, &said);
    code += (table->encode_meta)(bytes, 1, 1, &how, &said, &made);
    (table->free_bytes)(&made);
    code += (table->encode_file_meta)("a path", bytes, 1, 1, &how, &said, &why);
    (table->free_meta)(&said);
    code += (table->meta_file)("a path", &said, &why);
    (table->free_meta)(&said);
    code += (table->exif)(bytes, len, &read);
    code += (table->exif_turn)(room, 3, read.orientation, &found);
    code += IMGPIX_ABI_HAS(table, error_message) ? 1 : 0;
    code += IMGPIX_ABI_HAS(table, free_bytes) ? 1 : 0;
    code += IMGPIX_ABI_HAS(table, exif_turn) ? 1 : 0;
    return code + why + found;
}

int imgpix_implicit_sys_probe(const imgpix_abi *table, const uint8_t *bytes, size_t len, uint8_t *room)
{
    return every_member(table, bytes, len, room);
}
C

{
    my ($fine, $said) = compiled('header', $head . $live . $calls);
    ok($fine, 'the header and a call of every member compile with every one of those names live as a macro')
        or diag("a member or a call is taken up as a macro that XSUB.h makes under PERL_IMPLICIT_SYS.\n\n$said");
}

SKIP: {
    skip 'the consumer could not be turned into C here', 1 unless length $consumer;
    my ($fine, $said) = compiled('consumer', $head . $live . $consumer);
    ok($fine, 'and so does every call the consumer of t/abi-consumer makes')
        or diag("a call in t/abi-consumer/ImgpixConsumer.xs is taken up as such a macro.\n\n$said");
}

{
    # The same, and one call written as it must not be, through a member
    # with one of the names. If this compiled, the two above would prove
    # nothing.
    my $wrong = <<'C';

struct imgpix_probe_table { void (*free)(void *given); };

void imgpix_implicit_sys_wrong(struct imgpix_probe_table *table)
{
    table->free(NULL);
}
C
    my ($fine, $said) = compiled('wrong', $head . $live . $calls . $wrong);
    ok(!$fine, 'a call through a member named free, written with no brackets, does not compile under the same macros');
    like($said, qr/imgpix_was_taken_up_as_free/, 'and the compiler says it was taken up as the macro');

    my $right = $wrong;
    $right =~ s/table->free\(NULL\)/(table->free)(NULL)/ or die 'the probe was not rewritten';
    ($fine, $said) = compiled('right', $head . $live . $calls . $right);
    ok($fine, 'written with brackets it does, which is why the header says to write every call so') or diag($said);
}

done_testing;
