# ABSTRACT: A libgit2 remote (fetch / push)

package Git::Native::Remote;
our $VERSION = '0.007';
use Moo;
use Carp ();
use Scalar::Util ();
use Git::Libgit2::FFI ();
use Git::Libgit2 qw(
  oid_to_hex GIT_PASSTHROUGH GIT_EUSER GIT_DIRECTION_FETCH GIT_DIRECTION_PUSH
  fetch_options_prune_offset cert_hostkey_offsets
);
use Git::Native::Error qw( check_rc );
use FFI::Platypus::Buffer qw( scalar_to_buffer );
use FFI::Platypus::Memory qw( memcpy malloc free );
use Git::Native::Layout ();
use Git::Native::Credential ();
use Git::Native::Remote::Result ();
use MIME::Base64 qw( encode_base64 decode_base64 );
use Digest::SHA qw( sha1 sha256 hmac_sha1 );

# Register the per-ref callback types on the shared FFI instance. The types
# libgit2 ships (git_credential_acquire_cb, git_transport_certificate_check_cb)
# are declared in Git::Libgit2::FFI at module load; these two are new and only
# used here, so we register them locally. `->type` errors on duplicate names —
# guard with eval so re-entry (test isolation, re-require) is safe.
{
  my $ffi = Git::Libgit2::FFI::ffi();
  # git_remote_callbacks.update_tips:
  #   int (*)(const char *refname, const git_oid *a, const git_oid *b, void *data)
  eval {
    $ffi->type(
      '(string, opaque, opaque, opaque)->int' => 'git_remote_update_tips_cb',
    );
  };
  # git_remote_callbacks.push_update_reference:
  #   int (*)(const char *refname, const char *status, void *data)
  eval {
    $ffi->type(
      '(string, string, opaque)->int' => 'git_push_update_reference_cb',
    );
  };
  # git_remote_callbacks.push_negotiation:
  #   int (*)(const git_push_update **updates, size_t len, void *payload)
  eval {
    $ffi->type(
      '(opaque, size_t, opaque)->int' => 'git_push_negotiation_cb',
    );
  };
}

# libgit2 1.5.x struct layouts (probed). 1.9.x add fields at the end of
# git_remote_callbacks but the offsets up through `payload` are stable, so the
# callback offsets below hold across releases. What does not hold is a field
# sitting *behind* the embedded callbacks struct -- it moves when the struct
# grows (120 bytes in 1.5, 128 in 1.9). git_fetch_options.prune is the one such
# field we write, so its offset comes from Git::Libgit2::fetch_options_prune_offset
# instead of from this block; a stale value here would land on `update_refs`,
# which libgit2 1.9 prefers over `update_tips` and calls.
# Allocate buffers a bit larger than the C struct for forward-compat.
our $LAYOUT;
BEGIN { $LAYOUT = Git::Native::Layout::default() }
use constant {
  GIT_REMOTE_CALLBACKS_VERSION => 1,
  GIT_FETCH_OPTIONS_VERSION    => 1,
  GIT_PUSH_OPTIONS_VERSION     => 1,

  CALLBACKS_SIZE      => 256,   # actual 1.5: 120; 1.9: ~152
  FETCH_OPTIONS_SIZE  => 384,   # actual 1.5: 208
  PUSH_OPTIONS_SIZE   => 384,   # actual 1.5: 192

  # git_remote_callbacks, git_push_update and git_remote_head offsets come from
  # Git::Native::Layout, derived from the pointer size (the 64-bit values are
  # 24, 32, 48, 72, 80, 104 for the callbacks and 0, 8, 16, 36 for a push
  # update). Fields are function pointers after `version`; `payload` ends the
  # part that is stable from libgit2 1.5 to 1.9.
  CALLBACKS_CRED_OFFSET              => $LAYOUT->{callbacks_credentials},
  CALLBACKS_CERTCHECK_OFFSET         => $LAYOUT->{callbacks_certificate_check},
  CALLBACKS_UPDATE_TIPS_OFFSET       => $LAYOUT->{callbacks_update_tips},
  CALLBACKS_PUSH_UPDATE_REF_OFFSET   => $LAYOUT->{callbacks_push_update_reference},
  CALLBACKS_PUSH_NEGOTIATION_OFFSET  => $LAYOUT->{callbacks_push_negotiation},
  CALLBACKS_PAYLOAD_OFFSET           => $LAYOUT->{callbacks_payload},

  PUSH_UPDATE_SRC_REFNAME_OFFSET => $LAYOUT->{push_update_src_refname},
  PUSH_UPDATE_DST_REFNAME_OFFSET => $LAYOUT->{push_update_dst_refname},
  PUSH_UPDATE_SRC_OID_OFFSET     => $LAYOUT->{push_update_src_oid},
  PUSH_UPDATE_DST_OID_OFFSET     => $LAYOUT->{push_update_dst_oid},

  # git_cert_t (cert.cert_type @ offset 0)
  GIT_CERT_X509            => 1,
  GIT_CERT_HOSTKEY_LIBSSH2 => 2,

  # git_cert_ssh_t bits
  GIT_CERT_SSH_SHA1   => 2,
  GIT_CERT_SSH_SHA256 => 4,

  FETCH_OPTS_CALLBACKS_OFFSET => $LAYOUT->{fetch_options_callbacks},  # embedded
  PUSH_OPTS_CALLBACKS_OFFSET  => $LAYOUT->{push_options_callbacks},

  REMOTE_HEAD_NAME_OFFSET => $LAYOUT->{remote_head_name},
  PTR_SIZE                => $LAYOUT->{ptr_size},
};

has _handle => ( is => 'rw', required => 1 );
has _owner  => ( is => 'ro', required => 1 );  # Repository

sub url  { Git::Libgit2::FFI::git_remote_url(  $_[0]->_handle ) }
sub name { Git::Libgit2::FFI::git_remote_name( $_[0]->_handle ) }

# ---------- fetch / push ----------

# fetch(refspecs => [...], credentials => sub { ... }, prune => 0|1,
#       reflog_message => '...')
#
# Returns a Git::Native::Remote::Result describing the per-ref outcomes.
# libgit2 returns 0 even when refs were skipped as non-fast-forward — the
# only way to learn about it is via the update_tips callback we install.
sub fetch {
  my ( $self, %args ) = @_;
  my $refspecs_ref = $args{refspecs};

  # The update_tips callback records each accepted local ref update.
  my @updated;
  my ( $tips_thunk, $tips_keep ) = _make_update_tips_thunk( \@updated );

  my ( $sa_ptr, $sa_keep ) = _build_strarray( $refspecs_ref );

  my ( $opts_ptr, $opts_keep ) = _build_fetch_options(
    $args{credentials}, $args{prune}, $tips_thunk,
    $self->_ssh_port(GIT_DIRECTION_FETCH),
  );

  my $rc = Git::Libgit2::FFI::git_remote_fetch(
    $self->_handle, $sa_ptr, $opts_ptr,
    $args{reflog_message} // 'fetch',
  );
  check_rc $rc;

  return Git::Native::Remote::Result->new( updated => \@updated );
}

# push(refspecs => [...], credentials => sub { ... }, prune => 0|1,
#      negotiation => sub { my (@updates) = @_; ... })
#
# Returns a Git::Native::Remote::Result. libgit2 returns 0 even when the
# server rejected refs (pre-receive hook, protected ref, non-ff on a
# non-forced refspec); the push_update_reference callback carries the
# per-ref status the server sent. negotiation runs once before anything is
# sent, with one { src_refname, dst_refname, src, dst } hash per update; a
# false return or a die vetoes the push, which then throws GIT_EUSER.
sub push {
  my ( $self, %args ) = @_;
  my $original_refspecs = $args{refspecs} // [];
  my $refspecs_ref = $self->_expand_push_refspecs($original_refspecs);

  # --prune: connect, list remote refs in our refspec's destination
  # namespace, emit delete refspecs for the ones we don't have locally.
  # Pass ORIGINAL refspecs (still containing wildcards) so we can
  # recover the namespace pattern.
  if ( $args{prune} && @$original_refspecs ) {
    my @delete = $self->_compute_prune_deletes(
      $original_refspecs, $args{credentials},
    );
    CORE::push @$refspecs_ref, @delete;
  }

  # Per-ref outcomes from push_update_reference. status == NULL is success,
  # status == "" is server-reported success with no message, status != ""
  # is a rejection message. The callback only names the ref, so pair the
  # expanded refspecs with the local oids they carry first — that is where
  # an accepted entry's `to` comes from.
  my @rejected;
  my @updated;
  my ( $push_thunk, $push_keep ) = _make_push_update_thunk(
    \@rejected, \@updated, $self->_push_update_targets($refspecs_ref),
  );

  # negotiation: the caller's veto. $neg_state->{vetoed} tells a veto from a
  # transport failure once git_remote_push has returned; {error} carries the
  # message.
  my ( $neg_thunk, $neg_keep, $neg_state );
  if ( $args{negotiation} ) {
    $neg_state = {};
    ( $neg_thunk, $neg_keep ) =
      _make_push_negotiation_thunk( $args{negotiation}, $neg_state );
  }

  my ( $sa_ptr, $sa_keep ) = _build_strarray( $refspecs_ref );

  my ( $opts_ptr, $opts_keep ) = _build_push_options(
    $args{credentials}, $push_thunk, $self->_ssh_port(GIT_DIRECTION_PUSH),
    $neg_thunk,
  );

  my $rc = Git::Libgit2::FFI::git_remote_push(
    $self->_handle, $sa_ptr, $opts_ptr,
  );
  # Only a veto of ours gets the GIT_EUSER treatment: libgit2 reports a
  # non-zero callback return as the callback's own value and leaves no useful
  # message behind, so the error is built here instead of via check_rc.
  if ( $neg_state && $neg_state->{vetoed} ) {
    Git::Native::Error->throw(
      code    => GIT_EUSER,
      message => $neg_state->{error} // 'push aborted by the negotiation callback',
    );
  }
  check_rc $rc;

  return Git::Native::Remote::Result->new(
    updated  => \@updated,
    rejected => \@rejected,
  );
}

# List the remote-side refs (requires connecting first). Returns an
# arrayref of names. Caller passes credentials cb so private remotes work.
sub list_refs {
  my ( $self, %args ) = @_;
  $self->_connect( GIT_DIRECTION_FETCH, $args{credentials} );
  my @names;
  eval {
    check_rc Git::Libgit2::FFI::git_remote_ls(
      \my $heads_arr, \my $count, $self->_handle,
    );
    # heads_arr is git_remote_head**: an array of $count pointers,
    # each pointing to a git_remote_head whose .name (char*) lives at
    # offset REMOTE_HEAD_NAME_OFFSET.
    my $ffi = Git::Libgit2::FFI::ffi();
    for ( my $i = 0; $i < $count; $i++ ) {
      my $head_ptr = _peek_ptr( $heads_arr + $i * PTR_SIZE );
      my $name_ptr = _peek_ptr( $head_ptr + REMOTE_HEAD_NAME_OFFSET );
      my $name = $ffi->cast( 'opaque' => 'string', $name_ptr );
      CORE::push @names, $name;
    }
  };
  my $err = $@;
  Git::Libgit2::FFI::git_remote_disconnect( $self->_handle );
  die $err if $err;
  return \@names;
}

sub _connect {
  my ( $self, $direction, $cred_cb ) = @_;
  # Build a callbacks struct on the stack-ish (Perl-owned buffer).
  my $cb = "\0" x CALLBACKS_SIZE;
  my ($cb_ptr) = scalar_to_buffer($cb);
  check_rc Git::Libgit2::FFI::git_remote_init_callbacks(
    $cb_ptr, GIT_REMOTE_CALLBACKS_VERSION,
  );
  my @keep = ( \$cb );
  if ($cred_cb) {
    my ( $thunk, $thunk_keep ) = _make_credential_thunk($cred_cb);
    CORE::push @keep, $thunk_keep;
    my $ptr_val = Git::Libgit2::FFI::ffi->cast(
      'git_credential_acquire_cb' => 'opaque', $thunk,
    );
    my $pkt = Git::Native::Layout::pack_ptr($ptr_val);
    my ($pkt_p) = scalar_to_buffer($pkt);
    memcpy( $cb_ptr + CALLBACKS_CRED_OFFSET, $pkt_p, PTR_SIZE );
    CORE::push @keep, \$pkt;
  }
  _install_certcheck( $cb_ptr, 0, \@keep, $self->_ssh_port($direction) );
  check_rc Git::Libgit2::FFI::git_remote_connect(
    $self->_handle, $direction, $cb_ptr, 0, 0,
  );
  # Hold keepalive on $self so it survives until the next call frees it.
  $self->{_connect_keep} = \@keep;
  return $self;
}

# Compute delete refspecs for `--prune`: for each `[+]src:dst` with `*`,
# list remote refs matching the dst pattern, and emit a delete for each
# one whose local counterpart no longer exists.
sub _compute_prune_deletes {
  my ( $self, $refspecs, $cred_cb ) = @_;
  my $remote_names = $self->list_refs( credentials => $cred_cb );
  my %local;
  $local{$_} = 1 for @{ $self->_owner->reference_names };

  my @deletes;
  my %seen;
  # Walk *original* user refspecs to figure out the dst-pattern namespace.
  # We can't recover the dst-pattern from already-expanded specs.
  for my $rs (@$refspecs) {
    my ( $force, $src, $dst ) = $rs =~ /\A(\+?)([^:]+):(.+)\z/;
    next unless defined $src && $dst =~ /\*/;
    # Map remote ref → expected local name using dst→src.
    my $dst_re = quotemeta($dst); $dst_re =~ s/\\\*/(.*)/;
    $dst_re = qr/\A${dst_re}\z/;
    my $src_template = $src;
    for my $rname (@$remote_names) {
      my ($cap) = $rname =~ $dst_re;
      next unless defined $cap;
      my $expected_local = $src_template;
      $expected_local =~ s/\*/$cap/;
      next if $local{$expected_local};
      next if $seen{$rname}++;
      CORE::push @deletes, ":${rname}";
    }
  }
  return @deletes;
}

# Read N bytes from a raw C address into a Perl scalar.
sub _peek_bytes {
  my ( $addr, $len ) = @_;
  my $buf = "\0" x $len;
  my ($bp) = scalar_to_buffer($buf);
  memcpy( $bp, $addr, $len );
  return $buf;
}

# The pointer stored at $addr, read at the platform's pointer width.
sub _peek_ptr {
  my ($addr) = @_;
  return Git::Native::Layout::unpack_ptr( _peek_bytes( $addr, PTR_SIZE ) );
}

# libgit2 git_remote_push does NOT expand wildcard refspecs (unlike CLI
# git). We do it here: for each `+?src:dst` refspec containing `*`,
# enumerate matching local refs and emit one explicit refspec per ref.
sub _expand_push_refspecs {
  my ( $self, $refspecs ) = @_;
  $refspecs //= [];
  my @out;
  for my $rs (@$refspecs) {
    my ( $force, $src, $dst ) = $rs =~ /\A(\+?)([^:]+):(.+)\z/;
    if ( !defined $src || ( index( $src, '*' ) < 0 && index( $dst, '*' ) < 0 ) ) {
      CORE::push @out, $rs;
      next;
    }
    my $src_re = quotemeta($src);
    $src_re =~ s/\\\*/(.*)/;
    $src_re = qr/\A${src_re}\z/;

    my $names = $self->_owner->reference_names( glob => $src );
    for my $name (@$names) {
      my ($cap) = $name =~ $src_re;
      next unless defined $cap;
      my $expanded_dst = $dst;
      $expanded_dst =~ s/\*/$cap/;
      CORE::push @out, "${force}${name}:${expanded_dst}";
    }
  }
  return \@out;
}

# ---------- internals ----------

# Build a git_strarray pointing into Perl-owned memory. Returns
# ($strarray_ptr, $keepalive_scalars_ref). Caller must hold
# $keepalive_scalars_ref alive across the C call.
sub _build_strarray {
  my ($refspecs) = @_;
  $refspecs //= [];
  Carp::croak "_build_strarray: refspecs must be an arrayref"
    if ref $refspecs ne 'ARRAY';
  # Empty list → NULL strarray pointer, which libgit2 reads as
  # "use configured refspecs from .git/config".
  return ( 0, [] ) unless @$refspecs;

  # Copy each string so we have stable storage we control.
  my @copies = map { "$_" } @$refspecs;
  my @ptrs;
  for my $s (@copies) {
    my ($p) = scalar_to_buffer($s);
    CORE::push @ptrs, $p;
  }
  my $strings_buf = join '', map { Git::Native::Layout::pack_ptr($_) } @ptrs;
  my ($strings_ptr) = scalar_to_buffer($strings_buf);

  my $strarray = Git::Native::Layout::pack_ptr($strings_ptr)
    . Git::Native::Layout::pack_ptr( scalar(@copies), $LAYOUT->{size_t_size} );
  my ($sa_ptr) = scalar_to_buffer($strarray);

  # Keep refs to every buffer that owns memory referenced from $strarray.
  return ( $sa_ptr, [ \@copies, \$strings_buf, \$strarray ] );
}

sub _build_fetch_options {
  my ( $cred_cb, $prune, $update_tips_thunk, $ssh_port ) = @_;

  my $opts = "\0" x FETCH_OPTIONS_SIZE;
  my ($opts_ptr) = scalar_to_buffer($opts);
  check_rc Git::Libgit2::FFI::git_fetch_options_init(
    $opts_ptr, GIT_FETCH_OPTIONS_VERSION,
  );

  my @keep = ( \$opts );

  if ($cred_cb) {
    my ( $cb_thunk, $cb_keep ) = _make_credential_thunk($cred_cb);
    CORE::push @keep, $cb_keep;

    # Write the closure's C pointer into callbacks.credentials.
    my $cb_ptr_val = Git::Libgit2::FFI::ffi->cast(
      'git_credential_acquire_cb' => 'opaque', $cb_thunk,
    );
    my $cb_buf = Git::Native::Layout::pack_ptr($cb_ptr_val);
    my ($cb_buf_ptr) = scalar_to_buffer($cb_buf);
    memcpy( $opts_ptr + FETCH_OPTS_CALLBACKS_OFFSET + CALLBACKS_CRED_OFFSET,
            $cb_buf_ptr, PTR_SIZE );
    CORE::push @keep, \$cb_buf;
  }

  _install_certcheck(
    $opts_ptr, FETCH_OPTS_CALLBACKS_OFFSET, \@keep, $ssh_port,
  );

  if ($update_tips_thunk) {
    my $ptr_val = Git::Libgit2::FFI::ffi->cast(
      'git_remote_update_tips_cb' => 'opaque', $update_tips_thunk,
    );
    my $buf = Git::Native::Layout::pack_ptr($ptr_val);
    my ($bp) = scalar_to_buffer($buf);
    memcpy( $opts_ptr + FETCH_OPTS_CALLBACKS_OFFSET
            + CALLBACKS_UPDATE_TIPS_OFFSET, $bp, PTR_SIZE );
    CORE::push @keep, \$buf;
  }

  if ( defined $prune ) {
    my $val = $prune ? 1 : 2;   # 1 = PRUNE, 2 = NO_PRUNE
    my $pb  = pack 'l', $val;
    my ($pbp) = scalar_to_buffer($pb);
    memcpy( $opts_ptr + fetch_options_prune_offset, $pbp, 4 );
    CORE::push @keep, \$pb;
  }

  return ( $opts_ptr, \@keep );
}

sub _build_push_options {
  my ( $cred_cb, $push_update_thunk, $ssh_port, $negotiation_thunk ) = @_;

  my $opts = "\0" x PUSH_OPTIONS_SIZE;
  my ($opts_ptr) = scalar_to_buffer($opts);
  check_rc Git::Libgit2::FFI::git_push_options_init(
    $opts_ptr, GIT_PUSH_OPTIONS_VERSION,
  );

  my @keep = ( \$opts );

  if ($cred_cb) {
    my ( $cb_thunk, $cb_keep ) = _make_credential_thunk($cred_cb);
    CORE::push @keep, $cb_keep;

    my $cb_ptr_val = Git::Libgit2::FFI::ffi->cast(
      'git_credential_acquire_cb' => 'opaque', $cb_thunk,
    );
    my $cb_buf = Git::Native::Layout::pack_ptr($cb_ptr_val);
    my ($cb_buf_ptr) = scalar_to_buffer($cb_buf);
    memcpy( $opts_ptr + PUSH_OPTS_CALLBACKS_OFFSET + CALLBACKS_CRED_OFFSET,
            $cb_buf_ptr, PTR_SIZE );
    CORE::push @keep, \$cb_buf;
  }

  _install_certcheck(
    $opts_ptr, PUSH_OPTS_CALLBACKS_OFFSET, \@keep, $ssh_port,
  );

  if ($push_update_thunk) {
    my $ptr_val = Git::Libgit2::FFI::ffi->cast(
      'git_push_update_reference_cb' => 'opaque', $push_update_thunk,
    );
    my $buf = Git::Native::Layout::pack_ptr($ptr_val);
    my ($bp) = scalar_to_buffer($buf);
    memcpy( $opts_ptr + PUSH_OPTS_CALLBACKS_OFFSET
            + CALLBACKS_PUSH_UPDATE_REF_OFFSET, $bp, PTR_SIZE );
    CORE::push @keep, \$buf;
  }

  if ($negotiation_thunk) {
    my $ptr_val = Git::Libgit2::FFI::ffi->cast(
      'git_push_negotiation_cb' => 'opaque', $negotiation_thunk,
    );
    my $buf = Git::Native::Layout::pack_ptr($ptr_val);
    my ($bp) = scalar_to_buffer($buf);
    memcpy( $opts_ptr + PUSH_OPTS_CALLBACKS_OFFSET
            + CALLBACKS_PUSH_NEGOTIATION_OFFSET, $bp, PTR_SIZE );
    CORE::push @keep, \$buf;
  }

  return ( $opts_ptr, \@keep );
}

# Wrap a user coderef so it conforms to git_credential_acquire_cb.
# Returns ($closure, $keepalive). The closure must outlive the C call —
# the keepalive bundle is what the Remote method holds onto.
#
# NOTHING in here may die: the closure is called from libgit2's C frames,
# and a Perl exception unwinding across them is undefined behaviour. Every
# failure mode reports via warn and returns a negative rc, which libgit2
# propagates out of git_remote_fetch/push for check_rc to throw properly.
# git_error_set_str is not among the functions Git::Libgit2::FFI attaches;
# looked up on first use (the same pattern as Config->delete). GIT_ERROR_CALLBACK
# is 26 in libgit2 1.5 through 1.9.
my $error_set_str_fn;
use constant _GIT_ERROR_CALLBACK => 26;

# Give libgit2 a message of our own before a thunk returns a negative rc.
# Without it check_rc reads git_error_last(), which libgit2 neither clears on
# success nor sets here, and reports an earlier lookup's message (k49). Never
# dies: it runs inside a C callback.
sub _set_callback_error {
  my ($message) = @_;
  eval {
    $error_set_str_fn //= Git::Libgit2::FFI::ffi()->function(
      git_error_set_str => [ 'int', 'string' ] => 'int',
    );
    $error_set_str_fn->call( _GIT_ERROR_CALLBACK, $message );
    1;
  } or warn "could not set the libgit2 error message: $@";
  return;
}

sub _make_credential_thunk {
  my ($user_cb) = @_;
  my $ffi = Git::Libgit2::FFI::ffi();

  my $closure = $ffi->closure(sub {
    my ( $out_ptr, $url, $username_from_url, $allowed_types, $payload ) = @_;
    my $cred = eval {
      $user_cb->(
        url                => $url,
        username_from_url  => $username_from_url,
        allowed_types      => $allowed_types,
      );
    };
    if ($@) {
      my $err = $@;
      warn "credential callback died: $err";
      ( my $first = "$err" ) =~ s/\s+\z//;
      _set_callback_error("credential callback died: $first");
      return -1;
    }
    return GIT_PASSTHROUGH unless defined $cred;
    unless ( Scalar::Util::blessed($cred)
             && $cred->isa('Git::Native::Credential') ) {
      my $msg = "credentials callback must return a Git::Native::Credential "
              . "or undef, got " . _describe_value($cred);
      warn "$msg\n";
      _set_callback_error($msg);
      return -1;
    }

    # Disown the wrapper — libgit2 takes ownership on return 0.
    my $cred_handle = $cred->_disown;

    # *out_ptr = cred_handle  (write 8 bytes of pointer to the address
    # the caller gave us)
    my $pkt = Git::Native::Layout::pack_ptr($cred_handle);
    my ($pkt_p) = scalar_to_buffer($pkt);
    memcpy( $out_ptr, $pkt_p, PTR_SIZE );

    return 0;
  });

  # `sticky` would survive process-lifetime; we only need until the C
  # call returns, so just hand the closure to the caller's keepalive.
  return ( $closure, [ \$closure ] );
}

# Name a value for a diagnostic without ever dying on it — a blessed object
# may carry an overloaded (and throwing) stringifier, so report its class
# instead of interpolating it. Only used from inside FFI closures, where a
# die is not survivable.
sub _describe_value {
  my ($v) = @_;
  if ( my $class = Scalar::Util::blessed($v) ) { return "a $class object" }
  if ( my $type  = ref $v )                    { return "a $type reference" }
  my $str = "$v";
  $str = substr( $str, 0, 60 ) . '...' if length($str) > 63;
  return "the non-reference value '$str'";
}

# Build the update_tips closure (git_remote_callbacks.update_tips).
# Records each accepted ref update into the caller's $updated arrayref.
#
#   int cb(const char *refname, const git_oid *a, const git_oid *b, void *data)
#
# a is the old local tip; libgit2 passes a non-NULL pointer even when the
# ref didn't exist locally (the bytes are zero-filled — a zero SHA-1).
# We translate the all-zero "no previous ref" case to from => undef so
# callers can tell new-ref from same-oid updates without a magic constant.
# b is the new local tip, and is the all-zero oid when the ref was DELETED
# rather than moved — that is how a `prune => 1` fetch reports the refs it
# dropped (probed against a file:// remote). Same treatment: to => undef,
# which is also what the push side reports for a delete refspec, so
# `!defined $_->{to}` means "this ref is gone" on both operations.
#
# `reason` is always the empty string here: update_tips only fires for
# updates libgit2 accepted, and there is no server verdict on a fetch at all.
# It exists so a fetch entry and a push entry carry the identical key set —
# see Git::Native::Remote::Result.
#
# Returns 0 on success — returning non-zero aborts the fetch, which is what
# we want if libgit2 handed us something we cannot record (a NULL new tip),
# because the Result would otherwise lie by omission. Like every FFI closure
# here it must not let a die escape into libgit2's C frames, so the body runs
# under eval and reports via warn.
sub _make_update_tips_thunk {
  my ($updated) = @_;
  my $ffi = Git::Libgit2::FFI::ffi();
  my $closure = $ffi->closure(sub {
    my ( $refname, $a_ptr, $b_ptr, $payload ) = @_;

    my $ok = eval {
      die "update_tips callback got NULL b oid for ref '$refname'\n"
        unless $b_ptr;
      my $from = $a_ptr ? _oid_hex_if_nonzero($a_ptr) : undef;
      my $to   = _oid_hex_if_nonzero($b_ptr);
      CORE::push @$updated, {
        ref    => $refname,
        from   => $from,
        to     => $to,
        reason => '',
      };
      1;
    };
    if ( !$ok ) {
      warn "Git::Native update_tips callback failed: $@";
      return -1;
    }
    return 0;
  });
  return ( $closure, [ \$closure ] );
}

# Read a 20-byte git_oid out of a raw pointer and return its hex form, or
# undef when the 20 raw bytes are all zero. libgit2 uses the zero oid as a
# sentinel on both sides of update_tips: as the old tip it means "the ref did
# not exist here before", as the new tip it means "the ref was deleted".
sub _oid_hex_if_nonzero {
  my ($ptr) = @_;
  my $raw = _peek_bytes($ptr, 20);
  return undef if $raw eq "\0" x 20;
  return oid_to_hex($ptr);
}

# Build the push_update_reference closure (git_remote_callbacks.push_update_reference).
# Records each ref the server accepted (status NULL or "") into $updated and
# each rejected ref (status != NULL) into $rejected. status is the literal
# message from the server (e.g. "non-fast-forward", "pre-receive hook declined").
#
#   int cb(const char *refname, const char *status, void *data)
#
# $targets is the destination-refname => oid-hex map from
# _push_update_targets, so an accepted push entry carries the same
# { ref, from, to, reason } key set a fetch entry does. `from` is always
# undef: the previous remote-side oid is only knowable through a
# git_remote_ls snapshot taken before the push, and paying for that extra
# round trip on every push would be worse than an honest undef.
sub _make_push_update_thunk {
  my ( $rejected, $updated, $targets ) = @_;
  $targets //= {};
  my $ffi = Git::Libgit2::FFI::ffi();
  my $closure = $ffi->closure(sub {
    my ( $refname, $status, $payload ) = @_;
    # libgit2 normalises "no rejection" to NULL on the way in; a server that
    # sent an empty status string means the same thing.
    if ( !defined $status || $status eq '' ) {
      CORE::push @$updated, {
        ref    => $refname,
        from   => undef,
        to     => $targets->{$refname},
        reason => '',
      };
    }
    else {
      CORE::push @$rejected, { ref => $refname, reason => $status };
    }
    return 0;
  });
  return ( $closure, [ \$closure ] );
}

# Build the push_negotiation closure (git_remote_callbacks.push_negotiation).
# Calls $user_cb with one { src_refname, dst_refname, src, dst } hash per
# update, oids as hex with the zero oid as undef. A false return or an
# exception is a veto: the closure answers GIT_EUSER, which makes libgit2
# abort before anything is sent, and records it in $state so Remote->push can
# raise it as a Git::Native::Error rather than a generic transport failure.
#
#   int cb(const git_push_update **updates, size_t len, void *payload)
#
# Like every thunk it must not die into libgit2's C frames.
sub _make_push_negotiation_thunk {
  my ( $user_cb, $state ) = @_;
  my $ffi = Git::Libgit2::FFI::ffi();
  my $closure = $ffi->closure(sub {
    my ( $updates_ptr, $len, $payload ) = @_;
    my $verdict = eval {
      my @updates;
      for my $i ( 0 .. $len - 1 ) {
        my $u = _peek_ptr( $updates_ptr + $i * PTR_SIZE );
        CORE::push @updates, {
          src_refname => _peek_cstring( $u + PUSH_UPDATE_SRC_REFNAME_OFFSET ),
          dst_refname => _peek_cstring( $u + PUSH_UPDATE_DST_REFNAME_OFFSET ),
          src         => _oid_hex_if_nonzero( $u + PUSH_UPDATE_SRC_OID_OFFSET ),
          dst         => _oid_hex_if_nonzero( $u + PUSH_UPDATE_DST_OID_OFFSET ),
        };
      }
      $user_cb->(@updates) ? 1 : 0;
    };
    if ( !defined $verdict ) {
      my $err = $@;
      $err =~ s/\s+\z//;
      $state->{error} = "push negotiation callback died: $err";
      $verdict = 0;
    }
    return 0 if $verdict;
    $state->{vetoed} = 1;
    $state->{error} //= 'push aborted by the negotiation callback';
    return GIT_EUSER;
  });
  return ( $closure, [ \$closure ] );
}

# The string a char* stored at $addr points to, or undef for NULL.
sub _peek_cstring {
  my ($addr) = @_;
  my $ptr = _peek_ptr($addr);
  return undef unless $ptr;
  return Git::Libgit2::FFI::ffi()->cast( 'opaque' => 'string', $ptr );
}

# Map each expanded push refspec's destination refname to the oid the push
# puts there, so a push update can report `to` the way a fetch update does.
# push_update_reference only hands us a per-ref verdict, but the source side
# of the refspec is a local ref we can just look up — no extra network.
#
# The value is undef for a delete refspec (`:refs/x`, which is what
# `prune => 1` emits) — matching the deleted-ref convention on the fetch
# side — and also undef for a source that is not a local reference (a raw
# oid, a shorthand, a ref that vanished between expansion and push).
sub _push_update_targets {
  my ( $self, $refspecs ) = @_;
  my %target;
  for my $rs (@$refspecs) {
    my ( $src, $dst );
    if ( index( $rs, ':' ) >= 0 ) {
      ( $src, $dst ) = $rs =~ /\A\+?([^:]*):(.*)\z/;
    }
    else {
      # A refspec without a colon pushes the source to the same name.
      ($src) = $rs =~ /\A\+?(.*)\z/;
      $dst = $src;
    }
    next unless defined $dst && length $dst;
    $target{$dst} = ( defined $src && length $src )
      ? $self->_local_oid_hex($src)
      : undef;
  }
  return \%target;
}

# Hex oid a local refname points at, or undef if it does not resolve to
# one. Goes through resolve so a symbolic source (`HEAD:refs/heads/main`)
# reports the oid it points at rather than nothing. Never dies: an
# unresolvable push source is a missing `to`, not a failed push.
sub _local_oid_hex {
  my ( $self, $refname ) = @_;
  my $oid = eval { $self->_owner->reference($refname)->resolve->target };
  return undef unless $oid;
  return $oid->hex;
}

# ---------- host-key verification (certificate_check callback) ----------

# Write a certificate_check closure into a callbacks struct. $cb_base is the
# offset of the embedded git_remote_callbacks within $struct_ptr (0 for a
# bare callbacks struct, FETCH_OPTS_CALLBACKS_OFFSET or
# PUSH_OPTS_CALLBACKS_OFFSET for fetch/push options). Pushes keepalives.
# $ssh_port is the port the operation connects to (see _ssh_port): libgit2
# passes the callback the host name only, and known_hosts files a host under
# its port.
#
# libgit2 1.5.x + libssh2 has NO built-in known_hosts checking (that landed in
# 1.7). Without a certificate_check callback the ssh transport rejects every
# host with GIT_ECERTIFICATE (-17) "invalid or unknown remote ssh hostkey".
# So we always install one and verify the hostkey against ~/.ssh/known_hosts
# ourselves, mirroring what the `git` CLI does via OpenSSH.
sub _install_certcheck {
  my ( $struct_ptr, $cb_base, $keep, $ssh_port ) = @_;
  my ( $thunk, $thunk_keep ) = _make_certcheck_thunk($ssh_port);
  CORE::push @$keep, @$thunk_keep;
  my $ptr_val = Git::Libgit2::FFI::ffi->cast(
    'git_transport_certificate_check_cb' => 'opaque', $thunk,
  );
  my $buf = Git::Native::Layout::pack_ptr($ptr_val);
  my ($bp) = scalar_to_buffer($buf);
  memcpy( $struct_ptr + $cb_base + CALLBACKS_CERTCHECK_OFFSET, $bp, PTR_SIZE );
  CORE::push @$keep, \$buf;
  return;
}

# Build the certificate_check closure. Returns ($closure, $keepalive).
#
#   int cb(git_cert *cert, int valid, const char *host, void *payload)
#
# Return 0 to accept, <0 to reject (libgit2 aborts the connection with that
# code). For TLS (git_cert_x509) we honour libgit2's own `valid` flag so HTTPS
# remotes keep their normal CA validation. For SSH (git_cert_hostkey) we verify
# against known_hosts unless GIT_NATIVE_SSH_INSECURE is set (accept-all).
sub _make_certcheck_thunk {
  my ($ssh_port) = @_;
  my $ffi = Git::Libgit2::FFI::ffi();
  my $closure = $ffi->closure(sub {
    my ( $cert_ptr, $valid, $host, $payload ) = @_;
    my $ok = eval {
      my $cert_type = unpack 'l', _peek_bytes( $cert_ptr, 4 );
      return $valid ? 1 : 0 if $cert_type == GIT_CERT_X509;
      if ( $cert_type == GIT_CERT_HOSTKEY_LIBSSH2 ) {
        return 1 if $ENV{GIT_NATIVE_SSH_INSECURE};
        return _verify_known_host( $cert_ptr, $host, $ssh_port );
      }
      # Unknown cert kind — fall back to libgit2's own verdict.
      return $valid ? 1 : 0;
    };
    if ($@) {
      warn "Git::Native certificate check died: $@";
      return -1;
    }
    return $ok ? 0 : -1;
  });
  return ( $closure, [ \$closure ] );
}

# Verify an ssh hostkey against known_hosts using the SHA256 (preferred) or
# SHA1 fingerprint libssh2 computed for the negotiated key. Returns 1 on a
# match, 0 otherwise (with an actionable warning). The warnings name the host
# the way known_hosts files it for $port, since that is the entry to look for.
sub _verify_known_host {
  my ( $cert_ptr, $host, $port ) = @_;
  my $name = _known_hosts_name( $host, $port );
  # The git_cert_hostkey field offsets come from Git::Libgit2 (derived from
  # the ABI, karr #30); t/75-cert-hostkey-layout.t cross-checks them against
  # offsetof() wherever a C compiler is available.
  my %off  = cert_hostkey_offsets();
  my $bits = unpack 'l', _peek_bytes( $cert_ptr + $off{type}, 4 );

  my ( $digest, $want );
  if ( $bits & GIT_CERT_SSH_SHA256 ) {
    $digest = 'sha256';
    $want   = _peek_bytes( $cert_ptr + $off{sha256}, 32 );
  }
  elsif ( $bits & GIT_CERT_SSH_SHA1 ) {
    $digest = 'sha1';
    $want   = _peek_bytes( $cert_ptr + $off{sha1}, 20 );
  }
  else {
    warn "Git::Native: ssh hostkey for '$name' offers no SHA1/SHA256 "
       . "fingerprint to verify; rejecting\n";
    return 0;
  }

  my ( $matched, $host_seen, $revoked )
    = _known_hosts_match( $host, $digest, $want, $port );
  return 1 if $matched;

  # ssh-keyscan writes the [host]:port form itself when given the port.
  my $keyscan = 'ssh-keyscan '
    . ( $name eq $host ? '' : "-p $port " ) . $host;

  if ($revoked) {
    # No way around this one is offered: the key was taken out of service on
    # purpose, and a fresh ssh-keyscan would only fetch it again.
    warn "Git::Native: ssh hostkey for '$name' is marked \@revoked in "
       . "known_hosts; rejecting.\n";
  }
  elsif ($host_seen) {
    warn "Git::Native: ssh hostkey for '$name' did NOT match the "
       . "$host_seen known_hosts entr" . ( $host_seen == 1 ? 'y' : 'ies' )
       . " for it — server offered a key type you have not cached, or the "
       . "key changed. Run `$keyscan >> ~/.ssh/known_hosts`, or set "
       . "GIT_NATIVE_SSH_INSECURE=1 to bypass.\n";
  }
  else {
    my @files = _known_hosts_files();
    warn "Git::Native: ssh host '$name' is not in known_hosts (looked in "
       . join( ', ', @files ) . "). Run "
       . "`$keyscan >> ~/.ssh/known_hosts`, or set "
       . "GIT_NATIVE_SSH_INSECURE=1 to bypass.\n";
  }
  return 0;
}

# The port an SSH connection in $direction goes to: that of the push URL for
# a push when one is configured, of the URL otherwise. libgit2 has applied
# url.*.insteadOf to both by the time it hands them out.
sub _ssh_port {
  my ( $self, $direction ) = @_;
  my $url;
  $url = $self->_pushurl if $direction == GIT_DIRECTION_PUSH;
  $url //= $self->url;
  return _ssh_port_from_url($url);
}

# The remote's push URL, undef when it has none of its own.
sub _pushurl {
  my ($self) = @_;
  return Git::Libgit2::FFI::git_remote_pushurl( $self->_handle );
}

# Port of an SSH remote URL, 22 unless the URL names another one. The forms
# are the ones libgit2 parses: ssh://[user@]host[:port]/path (also git+ssh://
# and ssh+git://), and the scp-like [user@]host:path, which carries a port
# only in the bracketed spelling [user@host:port]:path. An IPv6 address sits
# in brackets of its own, so its colons are never taken for a port. Anything
# else (https://, file://, a local path) never reaches the host-key check and
# gets the default.
sub _ssh_port_from_url {
  my ($url) = @_;
  return 22 unless defined $url;
  my $host = qr/(?:\[[^\]]*\]|[^:\/\[\]]*)/;
  my $port;
  if ( $url =~ m{\A(?:ssh|git\+ssh|ssh\+git)://}i ) {
    ($port) = $url =~ m{\A[^:]+://(?:[^@/]*@)?$host:(\d+)(?:/|\z)};
  }
  else {
    ($port) = $url =~ m{\A\[(?:[^@/\[\]]*@)?$host:(\d+)\]:};
  }
  return $port ? $port + 0 : 22;
}

# The name known_hosts files a host under, as OpenSSH writes it: the bare
# host name on the default port, [host]:port on any other. Hashed entries
# carry the HMAC of this same string.
sub _known_hosts_name {
  my ( $host, $port ) = @_;
  return $host if !$port || $port == 22;
  return "[$host]:$port";
}

# The known_hosts files to consult, the user's before the system-wide one.
# The home directory is $HOME; on Windows %USERPROFILE% as well, because
# cmd.exe and PowerShell set no HOME and OpenSSH for Windows keeps its files
# under %USERPROFILE%\.ssh. Its system-wide file is %PROGRAMDATA%\ssh\
# ssh_known_hosts there. Without a home directory only the system-wide file
# is left.
sub _known_hosts_files {
  my $win = $^O eq 'MSWin32';
  my ( @files, %seen );
  for my $home ( $ENV{HOME}, $win ? $ENV{USERPROFILE} : () ) {
    next unless defined $home && length $home;
    next if $seen{$home}++;
    CORE::push @files, "$home/.ssh/known_hosts", "$home/.ssh/known_hosts2";
  }
  if ( !$win ) {
    CORE::push @files, '/etc/ssh/ssh_known_hosts';
  }
  elsif ( defined $ENV{PROGRAMDATA} && length $ENV{PROGRAMDATA} ) {
    CORE::push @files, "$ENV{PROGRAMDATA}/ssh/ssh_known_hosts";
  }
  return @files;
}

# Is the key with digest $want the cached one for $host on $port (22 when
# omitted)? Returns (matched, host_line_count, revoked): host_line_count
# distinguishes "host unknown" from "host known but key mismatch".
#
# A port other than 22 with nothing filed under [host]:port is looked up once
# more under the bare host name, as OpenSSH does: the same sshd reached on a
# second port offers the key already cached for the first. That only ever
# drops the port, and only for a port nothing is known about - an entry for
# [host]:port with another key is a mismatch and stays one, and a miss leaves
# the host unknown on that port. The offered key's type is not known here,
# only its fingerprint, so "nothing" means no entry of any key type.
sub _known_hosts_match {
  my ( $host, $digest, $want, $port ) = @_;
  my $name = _known_hosts_name( $host, $port );
  my ( $matched, $host_seen, $revoked )
    = _known_hosts_scan( $name, $digest, $want );
  return ( $matched, $host_seen, $revoked )
    if $name eq $host || $host_seen || $revoked;

  ( $matched, $host_seen, $revoked ) = _known_hosts_scan( $host, $digest, $want );
  return ( $matched, $matched ? $host_seen : 0, $revoked );
}

# Scan the known_hosts files for the entries of $name - a host as
# _known_hosts_name spells it - and compare each cached key's digest to
# $want. Returns (matched, host_line_count, revoked). A key that a @revoked
# line lists for the host never matches, whatever the other lines say - so
# every file is read to the end rather than stopping at the first hit.
sub _known_hosts_scan {
  my ( $name, $digest, $want ) = @_;
  my ( $matched, $revoked, $host_seen ) = ( 0, 0, 0 );
  for my $file ( _known_hosts_files() ) {
    next unless -r $file;
    open my $fh, '<', $file or next;
    while ( my $line = <$fh> ) {
      $line =~ s/\A\s+//;
      next if $line eq '' || $line =~ /\A[#\r\n]/;
      my @parts = split ' ', $line;
      my $marker = ( @parts && $parts[0] =~ /\A\@/ ) ? shift @parts : '';
      next if @parts < 3;
      next if $marker eq '@cert-authority';
      my $is_revoked = $marker eq '@revoked';
      my ( $hosts, undef, $key64 ) = @parts;
      next unless _host_in_field( $name, $hosts );
      $host_seen++ unless $is_revoked;
      my $blob = decode_base64($key64);
      next unless length $blob;
      my $got = $digest eq 'sha256' ? sha256($blob) : sha1($blob);
      next unless $got eq $want;
      if ($is_revoked) { $revoked = 1 }
      else             { $matched = 1 }
    }
    close $fh;
  }
  return ( ( $matched && !$revoked ) ? 1 : 0, $host_seen, $revoked );
}

# Does $name - a host as _known_hosts_name spells it - match a known_hosts
# host field? Handles hashed (|1|salt|hash via HMAC-SHA1), plain comma lists,
# [host]:port, * / ? wildcards and !negation. The port is part of the name
# and of the pattern, so both are compared as written: "[host]:2222" is that
# host on port 2222 only. Only "[host]:22" and "[host]" are folded to the
# bare name, being the default port spelled out. A negated pattern that
# matches takes the host out of the entry wherever it stands in the list.
sub _host_in_field {
  my ( $name, $field ) = @_;
  if ( $field =~ /\A\|1\|([^|]+)\|(.+)\z/ ) {
    my ( $salt64, $hash64 ) = ( $1, $2 );
    my $got = encode_base64( hmac_sha1( $name, decode_base64($salt64) ), '' );
    return $got eq $hash64;
  }
  my $found = 0;
  for my $pat ( split /,/, $field ) {
    next if $pat eq '';
    my $negated = $pat =~ s/\A!//;
    $pat = $1 if $pat =~ /\A\[([^\]]+)\](?::22)?\z/;
    my $hit = lc $pat eq lc $name;
    if ( !$hit && $pat =~ /[*?]/ ) {
      my $re = quotemeta $pat;
      $re =~ s/\\\*/.*/g;
      $re =~ s/\\\?/./g;
      $hit = $name =~ /\A$re\z/i;
    }
    next unless $hit;
    return 0 if $negated;
    $found = 1;
  }
  return $found;
}

sub DEMOLISH {
  my $self = shift;
  if ( my $h = $self->{_handle} ) {
    Git::Libgit2::FFI::git_remote_free($h);
  }
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Git::Native::Remote - A libgit2 remote (fetch / push)

=head1 VERSION

version 0.007

=head1 SYNOPSIS

  my $remote = $repo->remote('origin');
  say $remote->url;

  $remote->fetch(
    refspecs    => ['+refs/heads/*:refs/remotes/origin/*'],
    credentials => sub {
      my (%args) = @_;
      Git::Native::Credential->ssh_agent(
        username => $args{username_from_url} // 'git',
      );
    },
    prune => 1,
  );

  $remote->push(
    refspecs    => ['+refs/karr/*:refs/karr/*'],
    credentials => sub {
      Git::Native::Credential->userpass(
        username => 'git',
        password => $ENV{GITHUB_TOKEN},
      );
    },
  );

=head1 DESCRIPTION

Wraps C<git_remote*>. Supports the libgit2 credential acquire callback,
so SSH-agent / SSH-key / HTTPS-token auth all work without shelling out
to the C<git> binary.

The C<credentials> coderef accepted by C<fetch>, C<push> and C<list_refs>
is libgit2's credential-acquire callback. libgit2 invokes it only when the
transport actually issues an auth challenge — over C<file://> it is never
called at all — and it may invoke it more than once, once per auth type it
is prepared to try:

  credentials => sub {
    my (%args) = @_;
    # $args{url}                the URL libgit2 is authenticating against
    # $args{username_from_url}  user part of the URL, or undef
    # $args{allowed_types}      git_credential_t bitmask of the credential
    #                           kinds this transport will accept
    Git::Native::Credential->ssh_agent(
      username => $args{username_from_url} // 'git',
    );
  };

Return a L<Git::Native::Credential> to authenticate with it — libgit2 takes
ownership of it from that moment on. Return C<undef> to decline: that maps
to libgit2's C<GIT_PASSTHROUGH>, which makes it move on to the next auth
type instead of failing the operation outright. The credential you return
has to be of a kind listed in C<allowed_types>; libgit2 checks. The bitmask
values are libgit2's own (1 userpass-plaintext, 2 ssh-key, 8 default,
32 username, ...) — L<Git::Libgit2> exports no names for them yet.

Nothing may escape the callback: it runs inside libgit2's C frames, where a
Perl exception is undefined behaviour. The wrapper therefore contains every
failure — if your coderef dies, or returns anything other than a credential
or C<undef>, the reason is reported with C<warn> and an error code is
returned to libgit2, so the surrounding C<fetch> / C<push> fails with a
L<Git::Native::Error> whose message names the callback failure ("credential
callback died: ..."). Catch what you can inside the callback if you want a
better message than that.

SSH host keys are verified against C<known_hosts> by this module (libgit2
1.5 has no built-in check and would otherwise reject every host). A host
that is unknown, or whose cached key does not match, fails the connection
with a warning naming the C<ssh-keyscan> command that would fix it; setting
C<GIT_NATIVE_SSH_INSECURE=1> accepts any host key instead. HTTPS keeps
libgit2's own CA validation.

A host is looked up the way OpenSSH files it: under its bare name on port
22, and as C<[host]:port> on any other port, in plain and in hashed
(C<HashKnownHosts>) entries alike. The port is that of the URL the
operation connects to - the push URL for a push, if the remote has one.

An entry for C<[host]:2222> counts for that port only, never for port 22
or another port, and a different key in it is a mismatch. Only when
nothing at all is filed under C<[host]:port> is the key looked up once
more under the bare host name, and accepted if that entry carries exactly
this key - as OpenSSH does for one C<sshd> reachable on two ports. The
C<ssh-keyscan> command in the warning carries the port
(C<ssh-keyscan -p 2222 host>).

A host list may exclude hosts with C<!pattern>, and a key that an
C<@revoked> line lists for the host is rejected even when another line
still carries it; both hold for the lookup under the bare host name as
well. C<@cert-authority> lines are ignored - host certificates are not
supported.

The files read are F<.ssh/known_hosts> and F<.ssh/known_hosts2> under
C<$HOME>, then F</etc/ssh/ssh_known_hosts>. On Windows the home directory
is C<%HOME%> and C<%USERPROFILE%> (both, when they differ), since
C<cmd.exe> and PowerShell set no C<HOME>, and the system-wide file is
F<%PROGRAMDATA%\ssh\ssh_known_hosts>. A host that is not found is reported
together with the files that were searched.

=head2 url / name

  say $remote->url;    # file:///srv/git/karr.git
  say $remote->name;   # origin

C<url> is the remote's fetch URL (a separately configured
C<remote.E<lt>nameE<gt>.pushurl> is not exposed). C<name> is C<undef> for a
remote built with C<< $repo->remote_anonymous($url) >>, which exists only
in memory and is never written to the config.

=head2 fetch

  my $result = $remote->fetch(
    refspecs => ['+refs/heads/*:refs/remotes/origin/*'],
    prune    => 1,
  );
  say "$_->{ref}: ", $_->{from} // '(new)', ' -> ', $_->{to} // '(deleted)'
    for @{ $result->updated };

Fetch from the remote. Returns a L<Git::Native::Remote::Result>, not a
truth value: libgit2 returns 0 from C<git_remote_fetch> even when it
skipped individual refs (a non-fast-forward update on a refspec without
C<+>), so the list of refs that actually moved is the only trustworthy
report. C<< $result->updated >> holds one
C<< { ref => $refname, from => $oid_hex|undef, to => $oid_hex|undef,
reason => '' } >> per ref that changed locally — the same four keys a push
reports, see L<Git::Native::Remote::Result/updated>.

C<ref> is the local destination the refspec mapped to, not the remote's
name for it. C<from> is C<undef> for a ref that did not exist locally
before. C<to> is C<undef> when the ref was B<deleted> rather than moved,
which is how a C<< prune => 1 >> fetch reports the stale refs it dropped.
C<reason> is always the empty string on a fetch; it exists so fetch and
push entries have the same shape. Refs that were already up to date produce
no entry at all. C<< $result->rejected >> is always empty for a fetch —
libgit2's skip path does not route through the callback we install, so a
skipped ref shows up as a missing entry in C<updated>, not as a rejection.

Named arguments:

C<refspecs> — arrayref of refspecs. Omitted or empty means "use the
refspecs configured for this remote", the same as a bare C<git fetch>.

C<prune> — C<1> deletes local refs whose upstream counterpart is gone,
C<0> explicitly disables pruning even when the configuration asks for it,
and omitting it leaves the decision to
C<< remote.<name>.prune >> / C<< fetch.prune >>. This is libgit2's own
C<git_fetch_options.prune>, unlike the reimplemented push side.

C<credentials> — coderef, see above.

C<reflog_message> — reflog message written for the updated refs, default
C<fetch>.

=head2 push

  my $result = $remote->push(
    refspecs    => ['+refs/karr/*:refs/karr/*'],
    credentials => \&creds,
    negotiation => sub { my (@updates) = @_; ... },
  );
  die join ', ', map { "$_->{ref}: $_->{reason}" } @{ $result->rejected }
    if @{ $result->rejected };

Push to the remote. Returns a L<Git::Native::Remote::Result>, and
C<< $result->rejected >> is the part that matters: libgit2 returns 0 from
C<git_remote_push> as long as the transfer itself worked, even if the
server refused every single ref (pre-receive hook declined, protected
branch, non-fast-forward on a refspec without C<+>). Code that only checks
that C<push> did not throw will report a wholly rejected push as a success.

Rejected entries are C<< { ref => $remote_refname, reason => $message } >>
with the status string the server sent (C<non-fast-forward>,
C<pre-receive hook declined>, ...). Accepted refs land in
C<< $result->updated >> with the same four keys a fetch reports,
C<< { ref => $remote_refname, from => undef, to => $oid_hex|undef,
reason => '' } >>.

C<ref> is the ref's name on the B<remote> side here, not a local one — the
server reports its own names, and no attempt is made to map them back
through the refspec. C<to> is the OID the push put there, recovered from
the local source side of the refspec rather than from the server, which
only sends a per-ref verdict; it is C<undef> for a ref the push B<deleted>
(the delete refspecs C<< prune => 1 >> generates, or an explicit
C<< :refs/... >>), and also C<undef> when the source is not a local
reference we can resolve. C<from> is always C<undef> on a push: the
previous remote-side OID is only knowable from a ref listing taken before
the push, and C<push> will not spend an extra network round trip on it —
use C<list_refs> beforehand if you need it.

Both lists come from the server's report-status, so they are only as
detailed as the transport. libgit2's local (C<file://>) transport neither
runs receive hooks nor reports status, so against a local bare repository
every pushed ref is reported as accepted.

Wildcard refspecs are expanded by this module, not by libgit2:
C<git_remote_push> rejects C<+refs/karr/*:refs/karr/*> outright as "not a
valid reference". C<push> enumerates the local refs matching the source
pattern and emits one concrete refspec per match, splicing the captured
tail into the destination, so C<refs/karr/*:refs/backup/*> works too. The
consequence for callers: a push wildcard covers exactly the refs that
exist locally at that moment, and a pattern matching nothing contributes
nothing to the push rather than being an error. Fetch is unaffected —
there the server side enumerates.

C<prune =E<gt> 1> is likewise reimplemented; libgit2 has no equivalent of
C<git push --prune>. It connects to the remote, lists its refs, and for
every remote ref in the destination namespace whose local counterpart no
longer exists adds a C<:refs/...> delete refspec to the push. It therefore
needs an explicit C<refspecs> list and only takes effect for wildcard
refspecs — a concrete C<a:b> refspec spans no namespace to diff. The extra
connection uses the same C<credentials> callback, and the deleted refs are
reported in C<< $result->updated >> alongside the refs that were written,
distinguishable by their C<< to => undef >>.

C<negotiation> is the hook for what C<git push --force-with-lease> does,
which libgit2 has no option for. The coderef runs once, after the remote has
advertised its refs and before anything is sent, with one hash per ref the
push is about to write:

  { src_refname => 'refs/karr/x', dst_refname => 'refs/karr/x',
    src => $remote_oid_hex_or_undef, dst => $new_oid_hex_or_undef }

C<src> is what the B<remote> holds for the ref right now (C<undef> when it
does not exist there yet), C<dst> what the push writes (C<undef> for a
delete); both are hex. A false return or an exception aborts the push before
any object is sent, and C<push> throws a L<Git::Native::Error> with code
C<GIT_EUSER> (-7) whose message names the callback, or carries the exception
text. libgit2 never raises C<GIT_EUSER> for a transport problem of its own
here, so C<< $err->code == GIT_EUSER >> tells a veto from a failed
connection. Compare each C<src> against the value you expect to implement a
lease. The hook is exercised against C<file://> remotes; the network transports
are not covered by the test suite.

=head2 list_refs

  my $names = $remote->list_refs;
  # [ 'HEAD', 'refs/heads/main', 'refs/tags/v1.0' ]

Connect to the remote, read its ref advertisement, disconnect. Returns an
arrayref of the refnames as the B<remote> names them, C<HEAD> included: no
refspec mapping is applied and nothing is written to the local repository.
Takes an optional C<credentials> callback with the same contract as
C<fetch>. The connection is closed again even when the listing throws.

=head1 SEE ALSO

L<Git::Native::Credential>, L<Git::Native::Remote::Result>

=head1 SUPPORT

=head2 Issues

Please report bugs and feature requests at
L<https://github.com/Getty/p5-git-native/issues>.

=head1 CONTRIBUTING

Contributions are welcome! Please fork the repository and submit a pull request.

=head1 AUTHOR

Torsten Raudssus <getty@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by Torsten Raudssus <torsten@raudssus.de> L<https://raudssus.de/>.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
