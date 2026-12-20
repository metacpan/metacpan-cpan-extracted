package PDL::ML::Engine::TensorRT::EdgeLLM;

use 5.016;
use strict;
use warnings;
use Carp         qw(croak);
use File::Spec;
use Scalar::Util qw(blessed);
use PDL::LiteF;
use XSLoader;

our $VERSION = '0.016';
XSLoader::load('PDL::ML::Engine::TensorRT::EdgeLLM', $VERSION);

sub engine_name       { return 'tensorrt_edgellm'; }
sub backend_version   { return $VERSION; }
sub available_devices { return ('cuda'); }
sub device            { return $_[0]->{device} // 'cuda:0'; }

sub load {
  my ($class, $engine_dir, %opts) = @_;
  croak 'Usage: PDL::ML::Engine::TensorRT::EdgeLLM->load($engine_dir, %opts)'
    unless defined $engine_dir && length $engine_dir;
  return $class->new(engine_dir => $engine_dir, %opts);
}

sub new {
  my ($class, %args) = @_;
  croak 'engine_dir => $dir is required' unless defined $args{engine_dir} && length $args{engine_dir};
  my $mm_dir = defined $args{multimodal_dir} ? $args{multimodal_dir} : '';
  my $cuda_g = exists $args{cuda_graph} ? ($args{cuda_graph} ? 1 : 0) : 1;
  my $ptr    = _xs_create($args{engine_dir}, $mm_dir, $cuda_g);
  return bless {
    _ptr       => $ptr,
    engine_dir => $args{engine_dir},
    device     => 'cuda:0',
  }, $class;
}

sub _ids_bytes_to_pdl {
  my ($raw_ids) = @_;
  my $n = int(length($raw_ids) / 4);
  my $ids_pdl = zeroes(long, $n);
  if ($n > 0) {
    ${ $ids_pdl->get_dataref } = $raw_ids;
    $ids_pdl->upd_data;
  }
  return $ids_pdl;
}

sub _normalize_messages {
  my ($input, $system_prompt) = @_;
  my @msgs;
  if (defined $system_prompt && length $system_prompt) {
    push @msgs, { role => 'system', text => $system_prompt };
  }
  if (ref($input) eq 'ARRAY') {
    for my $m (@$input) {
      if (ref($m) eq 'HASH') {
        my $role = $m->{role} // 'user';
        my $text = $m->{text} // '';
        my $img  = $m->{image_path};
        if (!$text && ref($m->{parts}) eq 'ARRAY') {
          for my $p (@{ $m->{parts} }) {
            next unless ref($p) eq 'HASH';
            $text .= $p->{text} if defined $p->{text};
            $img  //= $p->{image_path} if defined $p->{image_path};
          }
        }
        push @msgs, { role => $role, text => $text, (defined $img ? (image_path => $img) : ()) };
      } else {
        push @msgs, { role => 'user', text => '' . $m };
      }
    }
  } else {
    push @msgs, { role => 'user', text => $input };
  }
  return \@msgs;
}

sub generate {
  my ($self, $prompt, %opts) = @_;
  croak 'generate($prompt, %opts) requires a prompt string or message arrayref' unless defined $prompt;
  my $sys_prompt  = defined $opts{system_prompt} ? $opts{system_prompt} : '';
  my $temperature = exists $opts{temperature} ? $opts{temperature} + 0.0 : 0.7;
  my $top_p       = exists $opts{top_p}       ? $opts{top_p} + 0.0       : 0.9;
  my $top_k       = exists $opts{top_k}       ? int($opts{top_k})        : 50;
  my $max_tokens  = exists $opts{max_new_tokens}
    ? int($opts{max_new_tokens})
    : (exists $opts{max_tokens} ? int($opts{max_tokens}) : 128);
  my $chat_tmpl   = exists $opts{apply_chat_template} ? ($opts{apply_chat_template} ? 1 : 0) : 1;

  my ($text, $raw_ids);
  if (ref($prompt) eq 'ARRAY') {
    my $msgs = _normalize_messages($prompt, $sys_prompt);
    ($text, $raw_ids) = _xs_generate_messages(
      $self->{_ptr}, $msgs, $temperature, $top_p, $top_k, $max_tokens, $chat_tmpl,
    );
  } else {
    ($text, $raw_ids) = _xs_generate(
      $self->{_ptr}, $prompt, $sys_prompt, $temperature, $top_p, $top_k, $max_tokens, $chat_tmpl,
    );
  }
  return $text unless wantarray;
  return ($text, _ids_bytes_to_pdl($raw_ids));
}

sub tokenize {
  my ($self, $text, %opts) = @_;
  croak 'tokenize($text) requires a string' unless defined $text;
  my $add_bos = $opts{add_bos} ? 1 : 0;
  my $add_eos = $opts{add_eos} ? 1 : 0;
  my $raw_ids = _xs_tokenize($self->{_ptr}, $text, $add_bos, $add_eos);
  return _ids_bytes_to_pdl($raw_ids);
}

sub decode {
  my ($self, $ids, %opts) = @_;
  croak 'decode($ids) requires a PDL ndarray or arrayref' unless defined $ids;
  my $skip = exists $opts{skip_special_tokens} ? ($opts{skip_special_tokens} ? 1 : 0) : 1;
  my $p = (blessed($ids) && $ids->isa('PDL')) ? $ids : long($ids);
  my $l = long($p)->sever;
  return _xs_decode($self->{_ptr}, ${ $l->get_dataref }, $skip);
}

sub get_embedding {
  my ($self, $text) = @_;
  croak 'get_embedding($text) requires a string' unless defined $text;
  my $raw = _xs_get_embedding($self->{_ptr}, $text);
  my $dim = int(length($raw) / 4);
  my $pdl = zeroes(float, $dim);
  if ($dim > 0) {
    ${ $pdl->get_dataref } = $raw;
    $pdl->upd_data;
  }
  return $pdl;
}

sub get_notify_fd {
  my ($self) = @_;
  return _xs_get_notify_fd($self->{_ptr});
}

sub generate_async {
  my ($self, $prompt, %opts) = @_;
  croak 'generate_async($prompt, %opts) requires a prompt string or message arrayref' unless defined $prompt;
  my $sys_prompt  = defined $opts{system_prompt} ? $opts{system_prompt} : '';
  my $temperature = exists $opts{temperature} ? $opts{temperature} + 0.0 : 0.7;
  my $top_p       = exists $opts{top_p}       ? $opts{top_p} + 0.0       : 0.9;
  my $top_k       = exists $opts{top_k}       ? int($opts{top_k})        : 50;
  my $max_tokens  = exists $opts{max_new_tokens}
    ? int($opts{max_new_tokens})
    : (exists $opts{max_tokens} ? int($opts{max_tokens}) : 128);
  my $chat_tmpl   = exists $opts{apply_chat_template} ? ($opts{apply_chat_template} ? 1 : 0) : 1;
  my $streaming   = $opts{streaming} ? 1 : 0;

  my $msgs = _normalize_messages($prompt, $sys_prompt);
  return _xs_generate_async(
    $self->{_ptr}, $msgs, $temperature, $top_p, $top_k, $max_tokens, $chat_tmpl, $streaming,
  );
}

sub is_job_done {
  my ($self, $job_id) = @_;
  return _xs_is_job_done($self->{_ptr}, int($job_id)) ? 1 : 0;
}

sub poll_tokens {
  my ($self, $job_id) = @_;
  my $raw = _xs_poll_tokens($self->{_ptr}, int($job_id));
  return _ids_bytes_to_pdl($raw);
}

sub collect_job {
  my ($self, $job_id) = @_;
  my ($text, $raw_ids) = _xs_collect_job($self->{_ptr}, int($job_id));
  return $text unless wantarray;
  return ($text, _ids_bytes_to_pdl($raw_ids));
}

sub create_session {
  my ($self, %opts) = @_;
  my $max_tokens  = exists $opts{max_new_tokens} ? int($opts{max_new_tokens}) : 512;
  my $temperature = exists $opts{temperature}    ? $opts{temperature} + 0.0   : 0.7;
  my $top_p       = exists $opts{top_p}          ? $opts{top_p} + 0.0         : 0.9;
  my $top_k       = exists $opts{top_k}          ? int($opts{top_k})          : 50;
  return _xs_create_session($self->{_ptr}, $max_tokens, $temperature, $top_p, $top_k);
}

sub destroy_session {
  my ($self, $session_id) = @_;
  _xs_destroy_session($self->{_ptr}, int($session_id));
  return 1;
}

sub session_push_content {
  my ($self, $session_id, $text, %opts) = @_;
  my $role = $opts{role} // 'user';
  _xs_session_push_content($self->{_ptr}, int($session_id), $role, $text // '');
  return 1;
}

sub session_poll_tokens {
  my ($self, $session_id) = @_;
  my $raw = _xs_session_poll_tokens($self->{_ptr}, int($session_id));
  return _ids_bytes_to_pdl($raw);
}

sub session_is_done {
  my ($self, $session_id) = @_;
  return _xs_session_is_done($self->{_ptr}, int($session_id)) ? 1 : 0;
}

sub release_spare_memory {
  my ($self) = @_;
  return _xs_release_spare_memory(ref($self) ? $self->{_ptr} : 0) == 0 ? 1 : 0;
}

sub _find_exe {
  my ($name, @extra_dirs) = @_;
  my @dirs = grep { defined && length } (
    @extra_dirs,
    (defined $ENV{PERL_LOCAL_LIB_ROOT} ? File::Spec->catdir($ENV{PERL_LOCAL_LIB_ROOT}, 'bin') : undef),
    (defined $ENV{HOME}                ? File::Spec->catdir($ENV{HOME}, 'perl5', 'bin')        : undef),
    split(/:/, ($ENV{PATH} // '')),
  );
  for my $d (@dirs) {
    my $cand = File::Spec->catfile($d, $name);
    return $cand if -x $cand;
  }
  return undef;
}

sub export_onnx {
  my ($class, %opts) = @_;
  my $model_dir  = $opts{model_dir}  // croak 'export_onnx requires model_dir => $dir';
  my $output_dir = $opts{output_dir} // croak 'export_onnx requires output_dir => $dir';
  my $device     = $opts{device}     // 'cuda';
  my $force      = $opts{force}      ? 1 : 0;

  if (!$force && -f File::Spec->catfile($output_dir, 'config.json')) {
    return $output_dir;
  }

  my $script = $opts{script_path} // _find_exe('tensorrt-edgellm-export-llm');
  croak 'tensorrt-edgellm-export-llm not found in PATH or ~/perl5/bin (pass script_path => ...)'
    unless defined $script && -f $script;

  my @cmd;
  if (defined $opts{python_bin}) {
    @cmd = ($opts{python_bin}, $script);
  } else {
    my ($vol, $sdir) = File::Spec->splitpath($script);
    my $co_py = File::Spec->catpath($vol, $sdir, 'python3');
    @cmd = (-x $co_py) ? ($co_py, $script) : ($script);
  }
  push @cmd, '--model_dir', $model_dir, '--output_dir', $output_dir, '--device', $device;
  push @cmd, '--output_hidden_states' if $opts{output_hidden_states};
  push @cmd, '--force'                if $force;

  local $ENV{TORCHDYNAMO_DISABLE} = 1;
  my $rc = system(@cmd);
  croak 'tensorrt-edgellm-export-llm failed (exit status ' . ($rc >> 8) . ')' if $rc != 0;
  return $output_dir;
}

sub build_engine {
  my ($class, %opts) = @_;
  my $onnx_dir   = $opts{onnx_dir}   // croak 'build_engine requires onnx_dir => $dir';
  my $engine_dir = $opts{engine_dir} // croak 'build_engine requires engine_dir => $dir';
  my $max_in     = exists $opts{max_input_len}         ? int($opts{max_input_len})         : 1024;
  my $max_kv     = exists $opts{max_kv_cache_capacity} ? int($opts{max_kv_cache_capacity}) : 4096;
  my $max_batch  = exists $opts{max_batch_size}        ? int($opts{max_batch_size})        : 4;
  my $max_lora   = exists $opts{max_lora_rank}         ? int($opts{max_lora_rank})         : 0;
  my $native_ops = $opts{use_trt_native_ops} ? 1 : 0;

  _xs_build($onnx_dir, $engine_dir, $max_in, $max_kv, $max_batch, $max_lora, $native_ops);
  return $engine_dir;
}

sub DESTROY {
  my ($self) = @_;
  _xs_free($self->{_ptr}) if $self->{_ptr};
  $self->{_ptr} = 0;
}

sub CLONE_SKIP { 1 }

1;

__END__

=head1 NAME

PDL::ML::Engine::TensorRT::EdgeLLM - NVIDIA TensorRT-Edge-LLM inference engine for PDL ndarrays

=head1 METHODS

=over 4

=item C<generate($prompt_or_messages, %opts)>

Runs synchronous generation for a prompt string or an arrayref of chat message
hashrefs (C<role>, C<text>, optional C<image_path> or C<parts>). Returns text
in scalar context or C<($text, $token_ids_pdl)> in list context.

=item C<tokenize($text, %opts)> / C<decode($ids_pdl, %opts)>

Encodes UTF-8 text to a 1-D C<PDL::long> ndarray of token IDs (supporting
C<add_bos>, C<add_eos>) and decodes token IDs back to UTF-8 text.

=item C<get_embedding($text)>

Returns a 256-dimensional L2-normalized C<PDL::float> token-ID hash fallback
vector derived from the tokenizer (TensorRT-Edge-LLM does not expose hidden
state embeddings directly).

=item C<get_notify_fd()> / C<generate_async($prompt_or_messages, %opts)> / C<is_job_done($job_id)> / C<poll_tokens($job_id)> / C<collect_job($job_id)>

Non-blocking worker-thread generation with a UNIX pipe notification descriptor
for L<AnyEvent> or L<IO::Async> loops. C<collect_job> croaks without discarding
the job if called before C<is_job_done> is true.

=item C<create_session(%opts)> / C<destroy_session($sid)> / C<session_push_content($sid, $text, %opts)> / C<session_poll_tokens($sid)> / C<session_is_done($sid)>

Stateful multi-turn chat sessions executed on the background worker thread.

=item C<release_spare_memory()>

Synchronizes the CUDA stream (if active), trims the default CUDA memory pool,
and calls C<malloc_trim(0)> on glibc platforms.

=back

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 by Google LLC. Same terms as Perl itself.

=head1 STABILITY NOTICE

This distribution is a Wave 2+ Layer 3b engine outside the Wave 1
L<PDL::ML> tensor-runner contract. Its API is anticipated to evolve in
a future release to unify with L<PDL::ML>.

=cut
