#!/usr/bin/env perl
use strict;
use warnings;
use Test2::V0;
use Config;
use FindBin;
use lib "$FindBin::Bin/lib";
use TestRepo;
use Git::Native::Remote ();
use Git::Native::Signature ();
use Git::Libgit2::FFI ();
use Git::Libgit2 ();
use Alien::Libgit2;
use ExtUtils::CBuilder;
use Path::Tiny;

# Remote, Signature and Repository->tag_names read and write libgit2 structs
# through raw memory. Where those offsets were written down for an 8-byte
# pointer, a perl with 4-byte pointers (i686) puts the callbacks into the wrong
# slots and segfaults, and Signature / tag_names die on pack templates ('Q')
# such a perl does not have. This file pins the layout two ways:
#
#   1. Git::Native::Layout is a pure function of the pointer width, so it can be
#      driven with 4 and with 8 on any machine. The 8 answers are exactly the
#      constants the distribution always used.
#   2. What this perl really uses is compared with offsetof() / sizeof against
#      the git2.h Alien::Libgit2 installed (compile-time only, like t/75 and
#      t/80; skipped with the reason without a compiler or a matching header).
#
# libgit2's own git_remote_init_callbacks cannot stand in for the second half:
# it zeroes every pointer, so there is no marker to find in the struct.

my $ffi_ptr = Git::Libgit2::FFI::ffi()->sizeof('opaque');
is $ffi_ptr, $Config{ptrsize}, 'FFI pointer width == $Config{ptrsize}';

subtest 'Layout is a pure function of the pointer width' => sub {
  ok eval { require Git::Native::Layout; 1 }, 'Git::Native::Layout loads'
    or do { diag $@; return };

  my $l8 = Git::Native::Layout::layout( ptr_size => 8 );
  is $l8,
    hash {
      field callbacks_credentials           => 24;
      field callbacks_certificate_check     => 32;
      field callbacks_update_tips           => 48;
      field callbacks_push_update_reference => 72;
      field callbacks_push_negotiation      => 80;
      field callbacks_payload               => 104;
      field fetch_options_callbacks         => 8;
      field push_options_callbacks          => 8;
      field push_update_src_refname         => 0;
      field push_update_dst_refname         => 8;
      field push_update_src_oid             => 16;
      field push_update_dst_oid             => 36;
      field remote_head_name                => 48;
      field strarray_count                  => 8;
      field strarray_size                   => 16;
      field signature_time                  => 16;
      field signature_offset                => 24;
      field signature_size                  => 28;
      field ptr_size                        => 8;
      field size_t_size                     => 8;
      end;
    },
    '8-byte pointers: exactly the constants that used to be hardcoded';

  my $l4 = Git::Native::Layout::layout( ptr_size => 4 );
  is $l4,
    hash {
      field callbacks_credentials           => 12;
      field callbacks_certificate_check     => 16;
      field callbacks_update_tips           => 24;
      field callbacks_push_update_reference => 36;
      field callbacks_push_negotiation      => 40;
      field callbacks_payload               => 52;
      field fetch_options_callbacks         => 4;   # follows `version` directly
      field push_options_callbacks          => 8;   # version + pb_parallelism
      field push_update_src_refname         => 0;
      field push_update_dst_refname         => 4;
      field push_update_src_oid             => 8;
      field push_update_dst_oid             => 28;
      field remote_head_name                => 44;
      field strarray_count                  => 4;
      field strarray_size                   => 8;   # char ** + size_t
      field signature_time                  => 8;
      field signature_offset                => 16;
      field signature_size                  => 20;
      field ptr_size                        => 4;
      field size_t_size                     => 4;
      end;
    },
    '4-byte pointers: every field moves with the pointer width';

  is Git::Native::Layout::default(),
    Git::Native::Layout::layout( ptr_size => $Config{ptrsize} ),
    'default() is this perl\'s layout';

  like dies { Git::Native::Layout::layout( ptr_size => 6 ) },
    qr/ptr_size must be 4 or 8/, 'an impossible pointer width is refused';
};

subtest 'pointers and size_t are read at their real width' => sub {
  skip_all 'Git::Native::Layout did not load'
    unless Git::Native::Layout->can('pack_ptr');

  is length Git::Native::Layout::pack_ptr(1),     $Config{ptrsize},
    'a packed pointer is ptrsize bytes';
  is length Git::Native::Layout::pack_ptr( 1, 4 ), 4, 'a 4-byte value is 4 bytes';
  is Git::Native::Layout::unpack_ptr( Git::Native::Layout::pack_ptr(0x12345678) ),
    0x12345678, 'pack_ptr / unpack_ptr round-trip';
  is Git::Native::Layout::unpack_ptr( pack 'L', 0xFFFFFFFF ), 0xFFFFFFFF,
    'a 4-byte pointer is unsigned';
};

subtest 'git_time_t is read as two 32-bit halves' => sub {
  skip_all 'Git::Native::Layout did not load'
    unless Git::Native::Layout->can('unpack_int64');

  my $little = unpack( 'C', pack( 'L', 1 ) ) == 1;
  # Build the 8 bytes by hand, so the test needs no 64-bit perl either.
  my $bytes = sub {
    my ( $hi, $lo ) = @_;
    return $little ? pack( 'L l', $lo, $hi ) : pack( 'l L', $hi, $lo );
  };
  is Git::Native::Layout::unpack_int64( $bytes->( 0, 0 ) ),          0, 'zero';
  is Git::Native::Layout::unpack_int64( $bytes->( 0, 1700000000 ) ), 1700000000,
    'a 2023 timestamp';
  is Git::Native::Layout::unpack_int64( $bytes->( 0, 0xFFFFFFFF ) ), 4294967295,
    'the low half is unsigned (2106)';
  is Git::Native::Layout::unpack_int64( $bytes->( 1, 0 ) ), 4294967296,
    'the high half counts 2**32';
  is Git::Native::Layout::unpack_int64( $bytes->( 0x1D, 0x4A8F6B20 ) ),
    0x1D * 4294967296 + 0x4A8F6B20, 'a timestamp past 2**37 is exact';
  is Git::Native::Layout::unpack_int64( $bytes->( -1, 0xFFFFFFFF ) ), -1,
    'sign extends: -1';
  is Git::Native::Layout::unpack_int64( $bytes->( -1, 0xFFFEAE80 ) ), -86400,
    'sign extends: a day before the epoch';
};

subtest 'Signature->from_handle reads the struct libgit2 allocated' => sub {
  for my $case (
    [ 'usual',          1700000000,  -330 ],
    [ 'before 1970',    -86400,      60 ],
    [ 'epoch',          0,           0 ],
    [ 'zone east',      1234567890,  840 ],
  ) {
    my ( $label, $time, $offset ) = @$case;
    my $ptr;
    Git::Libgit2::FFI::git_signature_new( \$ptr, 'Ada Lovelace',
      'ada@example.org', $time, $offset ) == 0
      or die "git_signature_new failed for $label";
    my $sig = Git::Native::Signature->from_handle($ptr);
    is $sig->name,   'Ada Lovelace',     "$label: name";
    is $sig->email,  'ada@example.org',  "$label: email";
    is $sig->when,   $time,              "$label: when";
    is $sig->offset, $offset,            "$label: offset";
  }
};

# ---- the compiled probe ---------------------------------------------------

my $c_source = <<'END_C';
#include <stddef.h>
#include <stdio.h>
#include <git2.h>

#define OFF(label, type, field) \
  printf(label " %lu\n", (unsigned long) offsetof(type, field))

int main(void) {
  printf("header_version %s\n", LIBGIT2_VERSION);
  OFF("callbacks_credentials",           git_remote_callbacks, credentials);
  OFF("callbacks_certificate_check",     git_remote_callbacks, certificate_check);
  OFF("callbacks_update_tips",           git_remote_callbacks, update_tips);
  OFF("callbacks_push_update_reference", git_remote_callbacks, push_update_reference);
  OFF("callbacks_push_negotiation",      git_remote_callbacks, push_negotiation);
  OFF("callbacks_payload",               git_remote_callbacks, payload);
  OFF("fetch_options_callbacks",         git_fetch_options,    callbacks);
  OFF("push_options_callbacks",          git_push_options,     callbacks);
  OFF("push_update_src_refname",         git_push_update,      src_refname);
  OFF("push_update_dst_refname",         git_push_update,      dst_refname);
  OFF("push_update_src_oid",             git_push_update,      src);
  OFF("push_update_dst_oid",             git_push_update,      dst);
  OFF("remote_head_name",                git_remote_head,      name);
  OFF("strarray_count",                  git_strarray,         count);
  OFF("signature_when",                  git_signature,        when);
  OFF("time_offset",                     git_time,             offset);
  printf("strarray_size %lu\n",  (unsigned long) sizeof(git_strarray));
  printf("size_t_size %lu\n",    (unsigned long) sizeof(size_t));
  printf("pointer_size %lu\n",   (unsigned long) sizeof(void *));
  printf("time_t_size %lu\n",    (unsigned long) sizeof(git_time_t));
  return 0;
}
END_C

my $builder = ExtUtils::CBuilder->new( quiet => 1 );
my $tmp     = Path::Tiny->tempdir('git-native-layout-probe-XXXXXXXX');
my $src     = $tmp->child('layout_probe.c');
$src->spew($c_source);
my $cc_log = $tmp->child('cc.log');

sub one_line {
  my ($text) = @_;
  return '' unless defined $text && length $text;
  $text =~ s/\s+/ /g;
  $text =~ s/\A\s|\s\z//g;
  return $text;
}

# The compiler is a child process writing to fd 2, so take fd 2 over with a
# real file and fold what lands there into the skip reason.
sub run_capturing {
  my ($code) = @_;
  open my $save_err, '>&', \*STDERR or die 'cannot dup STDERR: ' . $!;
  open STDERR, '>', "$cc_log"       or die 'cannot redirect STDERR: ' . $!;
  my $out = eval { $code->() };
  my $err = $@;
  open STDERR, '>&', $save_err      or die 'cannot restore STDERR: ' . $!;
  close $save_err;
  my $log = $cc_log->exists ? $cc_log->slurp : '';
  $cc_log->remove if $cc_log->exists;
  return ( $out, one_line($err), one_line($log) );
}

my @cflags = split ' ', Alien::Libgit2->cflags // '';
my ( $obj, $compile_err, $compile_log ) = run_capturing(sub {
  $builder->compile( source => "$src", extra_compiler_flags => \@cflags );
});
my $skip_probe;
$skip_probe = 'cannot compile the offsetof probe - no C compiler, or the libgit2 '
  . 'header is not reachable from Alien::Libgit2->cflags ("' . join( ' ', @cflags )
  . '"): ' . join( ' ', grep { length } $compile_err, $compile_log )
  unless $obj;

my %probe;
unless ($skip_probe) {
  my $exe = $tmp->child('layout_probe' . $Config{_exe})->stringify;
  my ( $linked, $link_err, $link_log ) = run_capturing(sub {
    $builder->link_executable( objects => [$obj], exe_file => $exe );
  });
  if ( $linked && -x $linked ) {
    if ( open my $fh, '-|', $linked ) {
      binmode $fh, ':crlf';    # the probe prints text, the pipe is binary on Windows
      %probe = map { chomp; split ' ', $_, 2 } <$fh>;
      close $fh;
    }
    $skip_probe = 'the offsetof probe produced no usable output'
      unless defined $probe{callbacks_payload};
  }
  else {
    $skip_probe = 'cannot link the offsetof probe: '
      . join( ' ', grep { length } $link_err, $link_log, "no compiler message; looking for $exe (linker returned " . ( $linked // 'nothing' ) . ")" );
  }
}
unless ($skip_probe) {
  my $runtime = scalar Git::Libgit2::version();
  my ($header) = ( $probe{header_version} // '' ) =~ /([0-9]+\.[0-9]+\.[0-9]+)/;
  $skip_probe = 'the header says libgit2 ' . ( $header // '?' )
    . ' but the loaded library reports ' . $runtime
    unless defined $header && $header eq $runtime;
}

SKIP: {
  skip $skip_probe, 5 if $skip_probe;
  note 'probe: ' . join( ', ', map { "$_=$probe{$_}" } sort keys %probe );

  subtest 'the platform the probe measured' => sub {
    is $probe{pointer_size}, $Config{ptrsize}, 'sizeof(void *) == $Config{ptrsize}';
    is $probe{time_t_size},  8,                'git_time_t is 64 bit';
    is $probe{size_t_size},  $Config{ptrsize},
      'size_t is as wide as a pointer (Layout assumes it)';
  };

  subtest 'Remote writes the callbacks where libgit2 reads them' => sub {
    my %want = (
      CALLBACKS_CRED_OFFSET             => 'callbacks_credentials',
      CALLBACKS_CERTCHECK_OFFSET        => 'callbacks_certificate_check',
      CALLBACKS_UPDATE_TIPS_OFFSET      => 'callbacks_update_tips',
      CALLBACKS_PUSH_UPDATE_REF_OFFSET  => 'callbacks_push_update_reference',
      CALLBACKS_PUSH_NEGOTIATION_OFFSET => 'callbacks_push_negotiation',
      CALLBACKS_PAYLOAD_OFFSET          => 'callbacks_payload',
      FETCH_OPTS_CALLBACKS_OFFSET       => 'fetch_options_callbacks',
      PUSH_OPTS_CALLBACKS_OFFSET        => 'push_options_callbacks',
      PUSH_UPDATE_SRC_REFNAME_OFFSET    => 'push_update_src_refname',
      PUSH_UPDATE_DST_REFNAME_OFFSET    => 'push_update_dst_refname',
      PUSH_UPDATE_SRC_OID_OFFSET        => 'push_update_src_oid',
      PUSH_UPDATE_DST_OID_OFFSET        => 'push_update_dst_oid',
      REMOTE_HEAD_NAME_OFFSET           => 'remote_head_name',
    );
    for my $const ( sort keys %want ) {
      my $code = Git::Native::Remote->can($const);
      ok $code, "Git::Native::Remote::$const exists" or next;
      is $code->(), $probe{ $want{$const} },
        "$const == $probe{ $want{$const} } ($want{$const})";
    }
    is Git::Native::Remote::PTR_SIZE(), $probe{pointer_size},
      'PTR_SIZE == sizeof(void *)';
  };

  subtest 'Signature reads the fields where libgit2 keeps them' => sub {
    is $probe{signature_when}, 2 * $Config{ptrsize},
      'git_signature.when follows the two pointers';
    is $probe{signature_when} + $probe{time_offset}, 2 * $Config{ptrsize} + 8,
      'git_time.offset follows the 64-bit time';
    if ( Git::Native::Layout->can('default') ) {
      my $l = Git::Native::Layout::default();
      is $l->{signature_time},   $probe{signature_when}, 'Layout signature_time';
      is $l->{signature_offset}, $probe{signature_when} + $probe{time_offset},
        'Layout signature_offset';
    }
  };

  subtest 'git_strarray is what tag_names allocates' => sub {
    is $probe{strarray_size}, 2 * $Config{ptrsize}, 'sizeof(git_strarray)';
    is $probe{strarray_count}, $Config{ptrsize}, 'count follows the pointer';
    if ( Git::Native::Layout->can('default') ) {
      my $l = Git::Native::Layout::default();
      is $l->{strarray_size},  $probe{strarray_size},  'Layout strarray_size';
      is $l->{strarray_count}, $probe{strarray_count}, 'Layout strarray_count';
    }
  };

  subtest 'Layout agrees with the probe field by field' => sub {
    skip_all 'Git::Native::Layout did not load'
      unless Git::Native::Layout->can('default');
    my $l = Git::Native::Layout::default();
    for my $field ( qw(
      callbacks_credentials callbacks_certificate_check callbacks_update_tips
      callbacks_push_update_reference callbacks_push_negotiation
      callbacks_payload fetch_options_callbacks push_options_callbacks
      push_update_src_refname push_update_dst_refname push_update_src_oid
      push_update_dst_oid remote_head_name strarray_count
    ) ) {
      is $l->{$field}, $probe{$field}, "$field == $probe{$field}";
    }
  };
}

done_testing;
