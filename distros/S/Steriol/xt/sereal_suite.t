#!perl
# Runs Sereal's own Encoder and Decoder tests against Steriol's Perl page,
# through a shim that puts Steriol behind Sereal's module names. Author
# test: set STERIOL_SEREAL_DIR to a built Sereal Perl tree (the folder
# holding Encoder/, Decoder/ and shared/). Sereal's tests are never bundled.
#
# The tests listed in %SKIP check Sereal's bytes or Sereal-only features;
# each has its reason. Every other test file must pass.
#
# With STERIOL_SUITE_FORMAT=sereal the shim writes Sereal documents
# (format => 'sereal') and reads them, and the tests of Sereal's bytes and
# of FREEZE that this allows run as well.
use v5.36;
use Test::More;
use File::Spec;
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use Cwd qw(abs_path);
use TAP::Parser;

my $dir = $ENV{STERIOL_SEREAL_DIR}
    or plan skip_all => 'set STERIOL_SEREAL_DIR to a built Sereal Perl tree';
$dir = abs_path($dir);
-d "$dir/Encoder/t" && -d "$dir/Decoder/t" && -d "$dir/shared/t/lib"
    or plan skip_all => "$dir is not a Sereal Perl tree";
-f "$dir/Encoder/lib/Sereal/Encoder/Constants.pm"
    or plan skip_all => "$dir is not built: Sereal::Encoder::Constants is missing";

# Reasons, grouped; then each skipped file with its group.
my %WHY = (
    bytes    => "checks Sereal's exact bytes or Sereal documents",
    compress => 'compression (Snappy, Zlib, Zstd): not in this release',
    checksum => 'checksums: not in this release',
    protocol => 'Sereal protocol versions and float wire options: Sereal-only',
    xs       => "Sereal's C internals (ptable, custom ops, buffer growth, flags)",
    classes  => 'class allow and deny lists, paranoid mode: not in this release',
    alias    => 'alias_smallint, alias_varint_under, use_undef: not in this release',
    freeze   => "FREEZE and THAW get the serializer name 'Steriol'",
    iterator => "PP only: encode resets each() on %ENV (pure Perl reads a magical hash only through its iterator)",
    messages => "checks Sereal's error messages",
);
my %SKIP = map { my ($g, @f) = @$_; map { $_ => $g } @f } (
    [ bytes => map("Encoder/t/$_.t", qw(005_flags 010_desperate 041_sorted_hash_keys 042_magic_strings
        043_alias_scalar_refs 044_magic_integers 044_magical_arrays 046_shared_key_dedup 098_corpus_portability
        106_regexp_modifiers 108_declarations 120_hdr_data 300_fail 902_regr_scalar_fastpath 903_regr_str_dedupe
        906_regr_sort_keys_opt)),
      map("Decoder/t/$_.t", qw(005_flags 010_desperate 015_protocol_v6 020_incremental 030_looks_like_sereal
        040_special_vars 060_each 080_set_readonly 090_thaw 091_thaw_order 092_thaw_scalar 094_thaw_allow
        098_corpus_portability 106_regexp_modifiers 108_declarations 110_nobless 160_recursion 190_customop
        195_backcompat 300_overload 400_utf8validate 500_utf8decoding 550_decode_into 900_regr_issue_15
        903_reentrancy 903_regr_oob_copy_shortbinary 904_regr_thaw_state_reuse 905_regr_savestack_scope
        905_regr_truncated_varint 906_regr_oob_offset_underflow 907_regr_varint_overflow
        908_regr_header_user_data_boundary 909_regr_frozen_object_payload 910_regr_copy_key_varint_error
        911_regr_zero_offset 912_regr_copy_boundary 913_regr_v1_header_offsets 914_undef_deadly
        916_header_suffix_boundary 917_vstring_boundary 918_object_payload 919_weak_object_blessing
        920_duplicate_undef_keys 921_weak_frozen_objects 922_thaw_replacements 923_thaw_argument_mutation
        924_container_count_boundaries 925_copy_classname_boundaries 926_tracked_pad_alias 927_copy_readonly
        928_shared_frozen_arguments 929_thaw_exception_cleanup 932_input_alias_incremental 933_copy_alias_keys
        935_regr_bare_aggregate_tags 936_regr_output_scalar_reuse 939_regr_unaligned_floats
        940_regr_start_offset_beyond_input 941_regr_regexp_copies 942_regr_alias_aggregate
        944_regr_copy_object_tag 946_regr_class_stash_creation 949_regr_nested_prealloc 951_regr_deep_hashref
        953_regr_empty_utf8_validate 953_regr_varint_inlining 955_regr_array_leaf_fastpath 956_regr_lazy_ptable
        957_regr_hash_fastpath 958_regr_copy_string_cow 964_regr_object_classname_track_flag
        965_regr_class_slots)) ],
    [ compress => map("Encoder/t/$_.t", qw(900_regr_compress_bounds 905_regr_protect_packet)),
      map("Decoder/t/$_.t", qw(150_dec_exception 155_zipbomb 938_regr_huge_decompressed_size
        947_default_max_uncompressed_size 952_regr_zlib_invalid_huffman 954_regr_zstd_ctx_reuse
        959_regr_snappy_truncated_copy)) ],
    [ checksum => map("Encoder/t/$_.t", qw(095_checksum_policy 097_checksum_versions 145_refuse_regexp)),
      map("Decoder/t/$_.t", qw(095_checksum_policy 097_checksum_versions 915_checksum_boundaries
        930_checksum_policy_env 931_checksum_inspection)) ],
    [ protocol => map("Encoder/t/$_.t", qw(015_protocol_v6 107_float_byteorder 132_callback_hash_mutation
        133_callback_array_mutation 136_retention_scan 137_callback_fetch_once 138_callback_same_size_mutation
        139_callback_encoder_lifetime 140_sorted_callback_cursor 142_cached_integer_values
        143_freeze_cache_ownership 144_callback_reuse_stress 171_weakref_rewrites)),
      'Decoder/t/107_float_byteorder.t' ],
    [ xs => map("Encoder/t/$_.t", qw(003_ptable 190_customop 901_forged_handle 901_regr_savestack_scope
        904_regr_buffer_growth)), 'Decoder/t/001_load.t', 'Decoder/t/948_regr_forged_handle.t' ],
    [ classes => map("Encoder/t/$_.t", qw(131_freeze_allow 134_callback_frozen_object_lifetime
        135_constructor_cleanup 141_predicate_callback_lifetime 146_class_policy 147_paranoid_float)),
      map("Decoder/t/$_.t", qw(095_allow_classes 095_paranoid 937_regr_header_callback_input_mutation
        940_regr_constructor_cleanup)) ],
    [ alias => map("Decoder/t/$_.t", qw(070_alias_options 071_alias_reserealize 943_regr_bless_alias_cache)) ],
    [ freeze => 'Encoder/t/130_freezethaw.t' ],
    [ messages => 'Decoder/t/902_bad_input.t', 'Decoder/t/945_regr_limit_options.t' ],
);
$SKIP{'Encoder/t/045_each_iterator.t'} = 'iterator' if $ENV{STERIOL_PP};

# STERIOL_SUITE_FORMAT=sereal: the shim writes Sereal documents (format =>
# 'sereal'), so the tests of Sereal's bytes and of FREEZE run too.
my $sereal = ($ENV{STERIOL_SUITE_FORMAT} // '') eq 'sereal';
my $fmt = $sereal ? q(format => 'sereal', ) : '';
my $looks = $sereal ? 'looks_like_sereal' : 'looks_like_steriol';
# These read or write Sereal documents and pass then; the rest of the bytes
# group sets older protocol versions (only 7 is written) or Sereal's internals.
if ($sereal) {
    delete @SKIP{ map("Encoder/t/$_.t", qw(005_flags 120_hdr_data 130_freezethaw)),
        map("Decoder/t/$_.t", qw(005_flags 040_special_vars 060_each 080_set_readonly 092_thaw_scalar
            110_nobless 195_backcompat 300_overload 550_decode_into 900_regr_issue_15 903_reentrancy
            904_regr_thaw_state_reuse 936_regr_output_scalar_reuse 964_regr_object_classname_track_flag
            965_regr_class_slots)) };
}

# The shim: Sereal::Encoder and Sereal::Decoder made of Steriol.
my $shim = tempdir(CLEANUP => 1);
make_path("$shim/Sereal");
my $version = do {
    open my $fh, '<', "$dir/Encoder/lib/Sereal/Encoder.pm" or die $!;
    my ($v) = map { /^our \$VERSION\s*=\s*'([^']+)'/ ? $1 : () } <$fh>;
    $v // '0';
};
spew("$shim/Sereal/Encoder.pm", <<"PM");
package Sereal::Encoder;
use v5.36;
use Exporter 'import';
use Carp ();
use Steriol::Encoder;
use Sereal::Encoder::Constants ();
our \$VERSION = '$version';
our \@EXPORT_OK = qw(encode_sereal encode_sereal_with_header_data sereal_encode_with_object);
our %EXPORT_TAGS = (all => \\\@EXPORT_OK);
my %PASS = map { \$_ => 1 } qw(croak_on_bless refuse_objects no_bless_objects freeze_callbacks
    max_recursion_depth canonical no_shared_hashkeys sort_keys canonical_refs dedupe_strings
    aliased_dedupe_strings undef_unknown stringify_unknown warn_unknown);
sub new (\$class, \$opt = undef) {
    my %o;
    for my \$k (sort keys %{ \$opt // {} }) {
        if (\$PASS{\$k}) { \$o{\$k} = \$opt->{\$k} }
        elsif (\$k eq 'protocol_version' && \$opt->{\$k} == Sereal::Encoder::Constants::SRL_PROTOCOL_VERSION()) { }
        elsif (\$opt->{\$k}) { Carp::croak("Steriol shim: unsupported Sereal option '\$k'") }
    }
    return bless { s => Steriol::Encoder->new({ $fmt%o }) }, \$class;
}
# \@_ as it came: a copy of the data's reference would count as a second
# holder of the top array or hash, and change its tag and depth.
sub encode { my \$s = shift->{s}; \$s->encode(\@_) }
sub encode_sereal { __PACKAGE__->new(\$_[1])->encode(\$_[0]) }
sub encode_sereal_with_header_data { __PACKAGE__->new(\$_[2])->encode(\$_[0], \$_[1]) }
sub sereal_encode_with_object { my \$s = shift; \$s->encode(\@_) }
1;
PM
spew("$shim/Sereal/Decoder.pm", <<"PM");
package Sereal::Decoder;
use v5.36;
use Exporter 'import';
use Carp ();
use Steriol::Decoder;
use Sereal::Decoder::Constants ();
our \$VERSION = '$version';
our \@EXPORT_OK = qw(decode_sereal looks_like_sereal decode_sereal_with_header_data
    scalar_looks_like_sereal sereal_decode_with_object sereal_decode_with_header_with_object
    sereal_decode_only_header_with_object sereal_decode_with_offset_with_object
    sereal_decode_with_header_and_offset_with_object sereal_decode_only_header_with_offset_with_object);
our %EXPORT_TAGS = (all => \\\@EXPORT_OK);
my %PASS = map { \$_ => 1 } qw(refuse_objects no_bless_objects no_thaw_objects max_recursion_depth validate_utf8
    max_num_hash_entries max_num_array_entries max_string_length max_uncompressed_size
    incremental set_readonly set_readonly_scalars);
sub new (\$class, \$opt = undef) {
    my %o;
    for my \$k (sort keys %{ \$opt // {} }) {
        if (\$PASS{\$k}) { \$o{\$k} = \$opt->{\$k} }
        elsif (!\$opt->{\$k}) { }
        else { Carp::croak("Steriol shim: unsupported Sereal option '\$k'") }
    }
    return bless { s => Steriol::Decoder->new(\\%o) }, \$class;
}
sub decode { my \$s = shift->{s}; \$s->decode(\@_) }
sub decode_with_header { my \$s = shift->{s}; \$s->decode_with_header(\@_) }
sub decode_only_header { my \$s = shift->{s}; \$s->decode_only_header(\@_) }
sub decode_with_offset { my \$s = shift->{s}; \$s->decode_with_offset(\@_) }
sub decode_with_header_and_offset { my \$s = shift->{s}; \$s->decode_with_header_and_offset(\@_) }
sub decode_only_header_with_offset { my \$s = shift->{s}; \$s->decode_only_header_with_offset(\@_) }
sub bytes_consumed (\$self) { \$self->{s}->bytes_consumed }
sub looks_like_sereal { my \$b = \@_ > 1 ? \$_[1] : \$_[0]; Steriol::Decoder->$looks(\$b) }
sub scalar_looks_like_sereal (\$b) { Steriol::Decoder->$looks(\$b) }
sub decode_sereal { my \$d = __PACKAGE__->new(\$_[1]); \@_ > 2 ? \$d->decode(\$_[0], \$_[2]) : \$d->decode(\$_[0]) }
sub decode_sereal_with_header_data { my \$d = __PACKAGE__->new(\$_[1]); \$d->decode_with_header(\$_[0], \@_[ 2 .. \$#_ ]) }
sub sereal_decode_with_object { my \$s = shift; \$s->decode(\@_) }
sub sereal_decode_with_header_with_object { my \$s = shift; \$s->decode_with_header(\@_) }
sub sereal_decode_only_header_with_object { my \$s = shift; \$s->decode_only_header(\@_) }
sub sereal_decode_with_offset_with_object { my \$s = shift; \$s->decode_with_offset(\@_) }
sub sereal_decode_with_header_and_offset_with_object { my \$s = shift; \$s->decode_with_header_and_offset(\@_) }
sub sereal_decode_only_header_with_offset_with_object { my \$s = shift; \$s->decode_only_header_with_offset(\@_) }
1;
PM

# Steriol from where this perl found it (blib or lib), Sereal's constants
# and test libraries from the tree; the shim first.
require Steriol::Encoder;
my $steriol = $INC{'Steriol/Encoder.pm'} =~ s{/Steriol/Encoder\.pm\z}{}r;
my @inc = ($shim, map { abs_path($_) } grep { -d } $steriol, "$steriol/../arch",
    "$dir/Encoder/lib", "$dir/Decoder/lib", "$dir/shared/t/lib");

my ($ran, %skipped) = (0);
for my $side (qw(Encoder Decoder)) {
    opendir my $dh, "$dir/$side/t" or die $!;
    for my $t (sort grep { /\.t\z/ } readdir $dh) {
        my $name = "$side/t/$t";
        if (my $g = $SKIP{$name}) { $skipped{$g}++; next }
        $ran++;
        chdir "$dir/$side" or die $!;
        my $p = TAP::Parser->new({ source => "t/$t", switches => [ map { "-I$_" } @inc ] });
        my @fail;
        while (my $r = $p->next) {
            push @fail, $r->as_string if $r->is_test && !$r->is_ok;
        }
        ok(!$p->has_problems, $name) or diag join "\n", grep { defined } @fail[ 0 .. 4 ];
    }
}
my $nskip = 0;
$nskip += $_ for values %skipped;
diag "$ran Sereal test files run, $nskip skipped:";
diag "  $skipped{$_} $WHY{$_}" for sort keys %skipped;
done_testing;

sub spew ($file, $text) {
    open my $fh, '>', $file or die "$file: $!";
    print $fh $text;
    close $fh or die "$file: $!";
}
