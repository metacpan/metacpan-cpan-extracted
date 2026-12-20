package PDL::ML::Transformers;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);
use Exporter 'import';
use PDL::ML;
use PDL::ML::Transformers::AutoConfig;
use PDL::ML::Transformers::AutoTokenizer;
use PDL::ML::Transformers::AutoProcessor;

our $VERSION = '0.001';

our @EXPORT_OK = qw(
    pipeline
    apply_chat_template
);

sub apply_chat_template {
    my ($messages, %opts) = @_;
    croak 'messages arrayref required' unless ref($messages) eq 'ARRAY';
    my $style = $opts{style} // 'chatml';
    my $out   = '';
    for my $m (@$messages) {
        my $role    = $m->{role}    // 'user';
        my $content = $m->{content} // $m->{text} // '';
        if ($style eq 'gemma') {
            my $grole = ($role eq 'assistant') ? 'model' : $role;
            $out .= '<start_of_turn>' . $grole . "\n" . $content . "<end_of_turn>\n";
        } else {
            $out .= '<|im_start|>' . $role . "\n" . $content . "<|im_end|>\n";
        }
    }
    if ($opts{add_generation_prompt}) {
        $out .= ($style eq 'gemma') ? "<start_of_turn>model\n" : "<|im_start|>assistant\n";
    }
    return $out;
}

sub pipeline {
    my ($task, %opts) = @_;
    croak 'task is required' unless defined $task && length $task;
    my $model = $opts{model} // croak 'model => $path_or_uri is required';
    my $engine = ref($model) ? $model : PDL::ML->load($model, device => ($opts{device} // 'auto'));
    return sub {
        my ($input, %run_opts) = @_;
        return $engine->can('generate')
            ? $engine->generate($input, %run_opts)
            : $engine->predict($input, %run_opts);
    };
}

1;

__END__

=head1 NAME

PDL::ML::Transformers - Pure-Perl inference analog to HuggingFace transformers for PDL::ML

=head1 SYNOPSIS

  use PDL::ML::Transformers qw(apply_chat_template pipeline);

  my $prompt = apply_chat_template(
      [
          { role => 'system', content => 'You are a concise assistant.' },
          { role => 'user',   content => 'Explain PDL broadcasting.' },
      ],
      style => 'gemma',
      add_generation_prompt => 1,
  );

  my $gen = pipeline('text-generation', model => '/path/to/model.gguf');
  my $out = $gen->($prompt, max_new_tokens => 128);

=head1 STATUS

This module is experimental; its API may change as the PDL::ML ecosystem evolves.

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 by Google LLC. Same terms as Perl itself.

=cut
