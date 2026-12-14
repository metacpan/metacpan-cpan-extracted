#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Config;
use File::Spec ();
use File::Temp ();

# Where perl keeps a system of its own for each interpreter, which is
# nearly every perl for Windows, XSUB.h makes macros of a number of
# ordinary names: free, open, close, read, write and rename among them. A
# member of the table with such a name could not be called there as
# table->member(...).
#
# Three things are held. No member of the table has a name from that list,
# which is read out of this perl's own XSUB.h. The header, and a call of
# every member, compile with every one of those names live as a macro that
# would spoil any call it was taken up in. And the same macros do spoil a
# call written to a member with such a name, so that the second of those is
# known to be a test.

my $xsub   = File::Spec->catfile($Config{archlibexp}, 'CORE', 'XSUB.h');
my $header = File::Spec->catfile('include', 'vidfrm_abi.h');
plan skip_all => "run from the dist's own directory: no $header" unless -f $header;
plan skip_all => "no perl headers: no $xsub" unless -f $xsub;

sub slurp { my ($path) = @_; open my $in, '<', $path or die "cannot read $path: $!"; local $/; return scalar <$in> }

my ($block) = slurp($xsub) =~ /^#if defined\(PERL_IMPLICIT_SYS\) && !defined\(PERL_CORE\)\n(.*?)^#endif\s+\/\* PERL_IMPLICIT_SYS && !PERL_CORE \*\//ms;
plan skip_all => 'XSUB.h of this perl is not laid out as the one this was written against' unless defined $block;

my @taken = $block =~ /^#\s*define\s+(\w+)\b/mg;
my %taken = map { $_ => 1 } @taken;
cmp_ok(scalar @taken, '>=', 100, 'XSUB.h makes macros of ' . scalar(@taken) . ' names where a perl keeps a system of its own');
ok($taken{free} && $taken{open} && $taken{close} && $taken{read} && $taken{write} && $taken{rename}, 'free, open, close, read, write and rename among them');

my $text = slurp($header);
(my $bare = $text) =~ s{/\*.*?\*/}{}gs;
my ($table) = $bare =~ /typedef struct \{\s*uint32_t abi_version;(.*?)\} vidfrm_abi;/s;
ok(defined $table, 'the table is declared in the header') or BAIL_OUT('no table in the header');
my @members = $table =~ /\(\*(\w+)\)\(/g;
is(scalar @members, 25, 'it has twenty-five members that are called');
is_deeply([ grep { $taken{$_} } @members ], [], 'and none of them has a name that XSUB.h makes a macro of');
my @fields;
for my $structure ($bare =~ /typedef struct \{(.*?)\} vidfrm_abi_\w+;/sg) {
    push @fields, $structure =~ /\b([A-Za-z_]\w*)\s*[,;]/g;
}
cmp_ok(scalar @fields, '>=', 34, 'the seven structures have ' . scalar(@fields) . ' members between them');
is_deeply([ grep { $taken{$_} } @fields, qw(abi_version size) ], [], 'and nothing else the header gives a name to has such a name');

plan skip_all => 'no compiler recorded in Config' unless $Config{cc};

# A macro in the place of each name that takes anything in brackets after
# it and leaves a word no structure has for a member.
my %data = map { $_ => 1 } qw(stdin stdout stderr stdoutf fd_set errno environ);
my $live = join '', map { "#undef $_\n#define $_(...) vidfrm_was_taken_up_as_$_\n" } grep { !$data{$_} } sort keys %taken;
my $dir = File::Temp::tempdir(CLEANUP => 1);

sub compiled {
    my ($name, $body) = @_;
    my $c = File::Spec->catfile($dir, "$name.c");
    my $o = File::Spec->catfile($dir, $name . ($Config{obj_ext} || '.o'));
    open my $out, '>', $c or die "cannot write $c: $!";
    print {$out} $body;
    close $out or die;
    my $log = `$Config{cc} -c -Iinclude -o "$o" "$c" 2>&1`;
    return ($? == 0, $log);
}

my $calls = <<'C';
int every_member(const vidfrm_abi *T, const uint8_t *rgba, const char *path)
{
    vidfrm_abi_planes p;
    vidfrm_abi_how how = { sizeof how, 16, 16, 30, 1, 1, 70, 1 };
    vidfrm_abi_show show = { sizeof show, 30, 1, 0, 0 };
    vidfrm_abi_writer *w = 0;
    vidfrm_abi_reader *r = 0;
    vidfrm_abi_player *s = 0;
    vidfrm_abi_written about;
    vidfrm_abi_info info;
    vidfrm_abi_item item = { VIDFRM_ABI_ITEM_TAG, VIDFRM_ABI_TYPE_TEXT, 0, "title", 0, (const uint8_t *)"t", 1, 0, 0 };
    vidfrm_abi_amended amended = { sizeof amended, 0, 0 };
    vidfrm_abi_meta *m = 0;
    const uint8_t *bytes;
    uint8_t id[16];
    size_t len;
    uint32_t wide, high;
    int why, key, code = 0;

    code += (T->error_message)(0) != 0;
    code += (T->planes_from_rgba)(rgba, 16, 16, &p);
    code += (T->rgba_from_planes)(&p, (uint8_t *)0);
    (T->free_planes)(&p);
    code += (T->coded)(rgba, &how, &p);
    code += (T->writer_begin)(path, &how, &w, &why);
    code += (T->writer_frame)(w, rgba, &why);
    code += (T->writer_end)(w, &about, &why);
    (T->writer_abandon)(w);
    code += (T->reader_open)(path, 256, &r, &info, &why);
    code += (T->reader_frame)(r, 0, &p);
    (T->reader_close)(r);
    code += (T->player_begin)(&show, &s);
    (T->player_size)(s, &wide, &high);
    code += (T->player_frame)(s, rgba, 16, 16, &key);
    (T->player_end)(s);
    code += (int)(T->player_next)(s);
    code += (T->writer_begin_with)(path, &how, &item, 1, &w, &why);
    code += (T->writer_frame_with)(w, rgba, rgba, 4, &why);
    code += (T->meta_open)(path, &m, &why);
    code += (T->meta_item)(m, 0, &item);
    (T->meta_close)(m);
    code += (T->reader_meta)(r, &m, &why);
    code += (T->reader_frame_data)(r, 0, 0, id, &bytes, &len, &why);
    code += (T->amend)(path, (const char *)0, &item, 1, VIDFRM_ABI_AMEND_CLEAR, &amended, &why);
    return code + VIDFRM_ABI_HAS(T, player_end) + VIDFRM_ABI_HAS(T, amend);
}
C
my ($ok, $log) = compiled('plain', "#include \"vidfrm_abi.h\"\n$calls");
ok($ok, 'the header and a call of every member compile') or diag($log);
($ok, $log) = compiled('live', "#include <stddef.h>\n#include <stdint.h>\n$live#include \"vidfrm_abi.h\"\n$calls");
ok($ok, 'and compile with every one of the ' . scalar(@taken) . ' names live as a macro') or diag(substr $log, 0, 2000);
# The control: a table with a member named free, called without brackets.
($ok, $log) = compiled('control', "#include <stddef.h>\n#include <stdint.h>\n${live}typedef struct { void (*free)(void *); } wrong;\nvoid f(const wrong *t, void *x) { t->free(x); }\n");
ok(!$ok, 'the same macros spoil a call to a member named free, so that is a test');

done_testing;
