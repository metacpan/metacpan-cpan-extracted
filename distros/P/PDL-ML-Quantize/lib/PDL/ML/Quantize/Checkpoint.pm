package PDL::ML::Quantize::Checkpoint;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);
use Exporter qw(import);
use File::Copy qw(copy);
use File::Path qw(make_path);
use File::Spec;
use JSON::PP qw(decode_json encode_json);
use PDL::LiteF;
use PDL::IO::Safetensors qw(safetensors_header);
use PDL::ML::Quantize qw(to_fp16 from_fp16 from_bf16 quantize_fp8_e4m3);
use PDL::ML::Quantize::AWQ qw(search_awq_scales quantize_awq_int4_modelopt);
use PDL::ML::Quantize::NVFP4 qw(quantize_nvfp4_modelopt);

our $VERSION   = '0.017';
our @EXPORT_OK = qw(quantize_checkpoint);

my @COPY_FILES = qw(
    tokenizer.json
    tokenizer_config.json
    chat_template.jinja
    generation_config.json
    processor_config.json
    special_tokens_map.json
    preprocessor_config.json
);

my %DTYPE_ELEM_SIZE = (
    F64     => 8,
    F32     => 4,
    F16     => 2,
    BF16    => 2,
    F8_E4M3 => 1,
    BOOL    => 1,
    I64     => 8,
    I32     => 4,
    I16     => 2,
    U8      => 1,
    I8      => 1,
);

sub _slurp_raw {
    my ($path) = @_;
    open my $fh, '<:raw', $path or croak "Cannot open '$path': $!";
    local $/;
    my $raw = <$fh>;
    close $fh;
    return $raw;
}

sub _slurp_json {
    my ($path) = @_;
    return decode_json(_slurp_raw($path));
}

sub _json_path_key {
    my (@parts) = @_;
    return join('/', map { length($_) . ':' . $_ } @parts);
}

sub _extract_json_float_literals {
    my ($raw) = @_;
    my %floats;
    my $pos = 0;
    my $len = length($raw);

    my $skip_ws = sub {
        pos($raw) = $pos;
        $pos = $+[0] if $raw =~ /\G[ \t\r\n]+/gcx;
        return;
    };

    my $parse_val;
    $parse_val = sub {
        my (@path) = @_;
        $skip_ws->();
        return if $pos >= $len;
        pos($raw) = $pos;
        if ($raw =~ /\G\{/gcx) {
            $pos = $+[0];
            $skip_ws->();
            pos($raw) = $pos;
            if ($raw =~ /\G\}/gcx) {
                $pos = $+[0];
                return;
            }
            while ($pos < $len) {
                $skip_ws->();
                pos($raw) = $pos;
                last unless $raw =~ /\G("(?:\\.|[^"\\])*")/gcx;
                my $k_raw = $1;
                $pos = $+[0];
                my $key = decode_json('[' . $k_raw . ']')->[0];
                $skip_ws->();
                pos($raw) = $pos;
                last unless $raw =~ /\G:/gcx;
                $pos = $+[0];
                $parse_val->(@path, 'k:' . $key);
                $skip_ws->();
                pos($raw) = $pos;
                if ($raw =~ /\G,/gcx) {
                    $pos = $+[0];
                    next;
                }
                if ($raw =~ /\G\}/gcx) {
                    $pos = $+[0];
                }
                last;
            }
            return;
        }
        if ($raw =~ /\G\[/gcx) {
            $pos = $+[0];
            $skip_ws->();
            pos($raw) = $pos;
            if ($raw =~ /\G\]/gcx) {
                $pos = $+[0];
                return;
            }
            my $idx = 0;
            while ($pos < $len) {
                $parse_val->(@path, 'i:' . $idx);
                $idx++;
                $skip_ws->();
                pos($raw) = $pos;
                if ($raw =~ /\G,/gcx) {
                    $pos = $+[0];
                    next;
                }
                if ($raw =~ /\G\]/gcx) {
                    $pos = $+[0];
                }
                last;
            }
            return;
        }
        if ($raw =~ /\G"(?:\\.|[^"\\])*"/gcx) {
            $pos = $+[0];
            return;
        }
        if ($raw =~ /\G(?:true|false|null)/gcx) {
            $pos = $+[0];
            return;
        }
        if ($raw =~ /\G(-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?)/gcx) {
            my $num = $1;
            $pos = $+[0];
            if ($num =~ /[.eE]/x) {
                $floats{_json_path_key(@path)} = $num;
            }
            return;
        }
        return;
    };

    $parse_val->();
    undef $parse_val;
    return \%floats;
}

sub _encode_json_preserving {
    my ($val, $floats, $enc, $depth, @path) = @_;
    my $r = ref($val);
    if ($r eq 'HASH') {
        my @keys = sort keys %{$val};
        return '{}' unless @keys;
        my $pad  = '  ' x ($depth + 1);
        my $cpad = '  ' x $depth;
        my @items = map {
            $pad . $enc->encode($_) . ': '
                . _encode_json_preserving($val->{$_}, $floats, $enc, $depth + 1, @path, 'k:' . $_)
        } @keys;
        return "{\n" . join(",\n", @items) . "\n" . $cpad . '}';
    }
    if ($r eq 'ARRAY') {
        my $n = scalar @{$val};
        return '[]' unless $n;
        my $pad  = '  ' x ($depth + 1);
        my $cpad = '  ' x $depth;
        my @items = map {
            $pad . _encode_json_preserving($val->[$_], $floats, $enc, $depth + 1, @path, 'i:' . $_)
        } 0 .. ($n - 1);
        return "[\n" . join(",\n", @items) . "\n" . $cpad . ']';
    }
    my $out = $enc->encode($val);
    if (defined $val && !$r && $out !~ /\A"/x) {
        my $pk = _json_path_key(@path);
        if (exists $floats->{$pk} && $val == (0 + $floats->{$pk})) {
            return $floats->{$pk};
        }
    }
    return $out;
}

sub _spew_json {
    my ($path, $data, $float_literals) = @_;
    my $json;
    if (defined $float_literals && %{$float_literals}) {
        my $enc = JSON::PP->new->utf8(1)->allow_nonref(1);
        $json = _encode_json_preserving($data, $float_literals, $enc, 0) . "\n";
    } else {
        $json = JSON::PP->new->utf8->canonical->pretty->encode($data);
    }
    open my $fh, '>:raw', $path or croak "Cannot write '$path': $!";
    print {$fh} $json or croak "Write failed on '$path': $!";
    close $fh or croak "Close failed on '$path': $!";
    return 1;
}

sub _load_input_index {
    my ($model_dir) = @_;
    my $index_path  = File::Spec->catfile($model_dir, 'model.safetensors.index.json');
    my %key_to_file;
    my @files;

    if (-f $index_path) {
        my $idx = _slurp_json($index_path);
        my $wm  = $idx->{weight_map} or croak "Missing weight_map in '$index_path'";
        my %seen;
        for my $k (keys %{$wm}) {
            my $rel = $wm->{$k};
            croak "Invalid shard path '$rel' in '$index_path'"
                if File::Spec->file_name_is_absolute($rel) || $rel =~ m{(?:\A|[\\/])\.\.(?:[\\/]|$)}x;
            my $full = File::Spec->catfile($model_dir, $rel);
            $key_to_file{$k} = $full;
            if (!$seen{$full}++) {
                push @files, $full;
            }
        }
    } else {
        my $single = File::Spec->catfile($model_dir, 'model.safetensors');
        croak "No model.safetensors or model.safetensors.index.json in '$model_dir'"
            unless -f $single;
        push @files, $single;
    }

    my %file_info;
    my %entries;
    for my $f (@files) {
        open my $fh, '<:raw', $f or croak "Cannot open '$f': $!";
        read($fh, my $lb, 8) == 8 or croak "Truncated safetensors header in '$f'";
        my $hlen = unpack('Q<', $lb);
        close $fh;
        my $hdr = safetensors_header($f);
        $file_info{$f} = { data_start => 8 + $hlen, header => $hdr };
        for my $k (keys %{$hdr}) {
            next if $k eq '__metadata__';
            if (!%key_to_file || ($key_to_file{$k} // '') eq $f) {
                $entries{$k} = {
                    file       => $f,
                    data_start => 8 + $hlen,
                    dtype      => $hdr->{$k}{dtype},
                    shape      => $hdr->{$k}{shape},
                    offsets    => $hdr->{$k}{data_offsets},
                };
            }
        }
    }
    return \%entries;
}

sub _read_raw_tensor {
    my ($entry) = @_;
    my ($start, $end) = @{ $entry->{offsets} };
    my $len = $end - $start;
    open my $fh, '<:raw', $entry->{file} or croak "Cannot open '$entry->{file}': $!";
    seek($fh, $entry->{data_start} + $start, 0) or croak "Seek failed on '$entry->{file}': $!";
    my $buf = '';
    if ($len > 0) {
        my $got = 0;
        while ($got < $len) {
            my $n = read($fh, $buf, $len - $got, $got);
            croak "Short read on '$entry->{file}': expected $len bytes, got $got"
                if !defined $n || $n == 0;
            $got += $n;
        }
    }
    close $fh;
    return $buf;
}

sub _raw_to_float_pdl {
    my ($raw, $dtype, $c_shape) = @_;
    my @pdims = reverse @{$c_shape};
    if ($dtype eq 'F32') {
        my $p = @pdims ? PDL->zeroes(PDL::float(), @pdims) : PDL->zeroes(PDL::float());
        ${ $p->get_dataref } = $raw;
        $p->upd_data;
        return $p;
    }
    if ($dtype eq 'BF16') {
        my $u = @pdims ? PDL->zeroes(PDL::ushort(), @pdims) : PDL->zeroes(PDL::ushort());
        ${ $u->get_dataref } = $raw;
        $u->upd_data;
        return from_bf16($u);
    }
    if ($dtype eq 'F16') {
        my $u = @pdims ? PDL->zeroes(PDL::ushort(), @pdims) : PDL->zeroes(PDL::ushort());
        ${ $u->get_dataref } = $raw;
        $u->upd_data;
        return from_fp16($u)->float;
    }
    if ($dtype eq 'F64') {
        my $d = @pdims ? PDL->zeroes(PDL::double(), @pdims) : PDL->zeroes(PDL::double());
        ${ $d->get_dataref } = $raw;
        $d->upd_data;
        return $d->float;
    }
    croak "Cannot decode dtype '$dtype' to float ndarray";
}

sub _is_multimodal_key {
    my ($k) = @_;
    return $k =~ /\A(?:model\.)?(?:vision_tower|audio_tower|embed_vision|embed_audio|multi_modal_projector)\./x;
}

sub _is_linear_weight_key {
    my ($k, $c_shape, $opts) = @_;
    return 0 unless $k =~ /\.weight\z/x;
    return 0 unless scalar(@{$c_shape}) == 2;
    return 0 if _is_multimodal_key($k);
    return 0 if $k =~ /(?:embed_tokens|embed_tokens_per_layer)\.weight\z/x;
    return 0 if $k eq 'lm_head.weight' && $opts->{keep_lm_head_fp16};
    return 0 if $k =~ /\.down_proj\.weight\z/x && $opts->{keep_down_proj_fp16};
    return 0 if $k =~ /norm\.weight\z/x;
    return 1 if $k =~ /\.(?:q|k|v|o|qkv|gate|up|down|gate_up|in|out|per_layer)_?proj(?:ection|_gate)?\.weight\z/x
             || $k =~ /\.per_layer_input_gate\.weight\z/x
             || $k =~ /\.layers\.\d+\..*\.weight\z/x;
    return 0;
}

sub _is_token_embedding_key {
    my ($k) = @_;
    return $k =~ /\A(?:model\.language_model\.|model\.)embed_tokens\.weight\z/x;
}

sub _is_ple_embedding_key {
    my ($k) = @_;
    return $k =~ /\A(?:model\.language_model\.|model\.)embed_tokens_per_layer\.weight\z/x;
}

sub _write_entry_raw {
    my ($dfh, $header, $offset_ref, $name, $dtype, $c_shape, $raw) = @_;
    my $len = length($raw);
    print {$dfh} $raw or croak "Failed writing ndarray '$name': $!";
    $header->{$name} = {
        dtype        => $dtype,
        shape        => [ map { int($_) } @{$c_shape} ],
        data_offsets => [ ${$offset_ref}, ${$offset_ref} + $len ],
    };
    ${$offset_ref} += $len;
    return 1;
}

sub _write_entry_pdl {
    my ($dfh, $header, $offset_ref, $name, $dtype, $pdl) = @_;
    my $contig  = $pdl->make_physical;
    my @c_shape = reverse $contig->dims;
    my $raw     = ${ $contig->get_dataref };
    return _write_entry_raw($dfh, $header, $offset_ref, $name, $dtype, \@c_shape, $raw);
}

sub quantize_checkpoint {
    my (%args) = @_;
    my $model_dir  = $args{model_dir}  // croak 'model_dir is required';
    my $output_dir = $args{output_dir} // croak 'output_dir is required';
    my $quant      = $args{quantization} // 'int4_awq';
    croak "Unsupported quantization '$quant' (expected int4_awq, nvfp4, fp8, or fp16)"
        unless $quant =~ /\A(?:int4_awq|nvfp4|fp8|fp16)\z/x;

    my %opts = (
        group_size                   => $args{group_size}                   // 128,
        token_embedding_quantization => $args{token_embedding_quantization} // 'none',
        ple_embedding_quantization   => $args{ple_embedding_quantization}   // 'none',
        keep_down_proj_fp16          => exists $args{keep_down_proj_fp16} ? $args{keep_down_proj_fp16} : 1,
        keep_lm_head_fp16            => exists $args{keep_lm_head_fp16}   ? $args{keep_lm_head_fp16}   : 1,
        skip_multimodal              => exists $args{skip_multimodal}     ? $args{skip_multimodal}     : 0,
        cast_unquantized_fp16        => exists $args{cast_unquantized_fp16} ? $args{cast_unquantized_fp16} : 0,
        require_alignment            => $args{require_alignment} // 0,
        calibrator                   => $args{calibrator},
    );

    my $config_path   = File::Spec->catfile($model_dir, 'config.json');
    croak "Missing config.json in '$model_dir'" unless -f $config_path;
    my $config_raw    = _slurp_raw($config_path);
    my $config_floats = _extract_json_float_literals($config_raw);
    my $config        = decode_json($config_raw);
    my $entries       = _load_input_index($model_dir);

    make_path($output_dir) unless -d $output_dir;
    my $tmp_data = File::Spec->catfile($output_dir, 'model.safetensors.data.tmp');
    open my $dfh, '>:raw', $tmp_data or croak "Cannot open '$tmp_data': $!";

    my %out_header;
    my $offset = 0;
    my %quantized_layers;
    my $has_lm_head = exists $entries->{'lm_head.weight'} ? 1 : 0;
    my $embed_quantized = 0;
    my $embed_untied_entry;
    my $n_quantized         = 0;
    my $n_copied            = 0;
    my $has_unquantized_2d  = 0;

    for my $key (sort keys %{$entries}) {
        my $entry = $entries->{$key};
        next if $opts{skip_multimodal} && _is_multimodal_key($key);

        my $dtype   = $entry->{dtype};
        my $c_shape = $entry->{shape};
        (my $layer_name = $key) =~ s/\.weight\z//x;

        if ((_is_token_embedding_key($key) && $opts{token_embedding_quantization} eq 'fp8')
            || (_is_ple_embedding_key($key) && $opts{ple_embedding_quantization} eq 'fp8'))
        {
            my $raw = _read_raw_tensor($entry);
            if (_is_token_embedding_key($key)) {
                $embed_quantized = 1;
                $embed_untied_entry = $entry if !$has_lm_head;
            }
            my $wf = _raw_to_float_pdl($raw, $dtype, $c_shape);
            my $qf = quantize_fp8_e4m3($wf);
            _write_entry_pdl($dfh, \%out_header, \$offset, $key, 'F8_E4M3', $qf->{data});
            _write_entry_pdl($dfh, \%out_header, \$offset, $layer_name . '.weight_scale', 'F32', $qf->{scale});
            $quantized_layers{$layer_name} = { quant_algo => 'FP8' };
            $n_quantized++;
            next;
        }

        if ($quant ne 'fp16' && _is_linear_weight_key($key, $c_shape, \%opts)) {
            my ($out_f, $in_f) = @{$c_shape};
            my $align = $opts{require_alignment};
            my $can_quant = 1;
            if ($align > 0 && (($out_f % $align) != 0 || ($in_f % $align) != 0)) {
                $can_quant = 0;
            }
            if ($quant eq 'int4_awq' && (($out_f % 2) != 0 || ($in_f % $opts{group_size}) != 0)) {
                $can_quant = 0;
            }
            if ($quant eq 'nvfp4' && ($in_f % 16) != 0) {
                $can_quant = 0;
            }

            if ($can_quant) {
                my $raw = _read_raw_tensor($entry);
                my $wf  = _raw_to_float_pdl($raw, $dtype, $c_shape);

                if ($quant eq 'int4_awq') {
                    my $awq_s;
                    if (defined $opts{calibrator}) {
                        my $act = eval { $opts{calibrator}->channel_mean_abs($layer_name) };
                        if (defined $act) {
                            $awq_s = search_awq_scales($wf, $act, group_size => $opts{group_size})->{scales};
                        }
                    }
                    my $qm = quantize_awq_int4_modelopt($wf, $awq_s, group_size => $opts{group_size});
                    _write_entry_pdl($dfh, \%out_header, \$offset, $key, 'U8', $qm->{weight});
                    _write_entry_pdl($dfh, \%out_header, \$offset, $layer_name . '.weight_scale', 'F32', $qm->{weight_scale});
                    _write_entry_pdl($dfh, \%out_header, \$offset, $layer_name . '.pre_quant_scale', 'F16', $qm->{pre_quant_scale});
                    $quantized_layers{$layer_name} = {
                        quant_algo      => 'W4A16_AWQ',
                        group_size      => int($opts{group_size}),
                        has_zero_point  => JSON::PP::false,
                        pre_quant_scale => JSON::PP::true,
                    };
                } elsif ($quant eq 'nvfp4') {
                    my $qm = quantize_nvfp4_modelopt($wf);
                    _write_entry_pdl($dfh, \%out_header, \$offset, $key, 'U8', $qm->{weight});
                    _write_entry_pdl($dfh, \%out_header, \$offset, $layer_name . '.weight_scale', 'F8_E4M3', $qm->{weight_scale});
                    _write_entry_pdl($dfh, \%out_header, \$offset, $layer_name . '.weight_scale_2', 'F32', $qm->{weight_scale_2});
                    $quantized_layers{$layer_name} = {
                        quant_algo => 'NVFP4',
                        group_size => 16,
                    };
                } elsif ($quant eq 'fp8') {
                    my $qf = quantize_fp8_e4m3($wf);
                    _write_entry_pdl($dfh, \%out_header, \$offset, $key, 'F8_E4M3', $qf->{data});
                    _write_entry_pdl($dfh, \%out_header, \$offset, $layer_name . '.weight_scale', 'F32', $qf->{scale});
                    $quantized_layers{$layer_name} = { quant_algo => 'FP8' };
                }
                $n_quantized++;
                next;
            }
        }

        my $raw = _read_raw_tensor($entry);
        if (($quant eq 'fp16' || $opts{cast_unquantized_fp16}) && ($dtype eq 'BF16' || $dtype eq 'F32')) {
            my $wf = _raw_to_float_pdl($raw, $dtype, $c_shape);
            my $f16 = to_fp16($wf);
            _write_entry_pdl($dfh, \%out_header, \$offset, $key, 'F16', $f16);
        } else {
            _write_entry_raw($dfh, \%out_header, \$offset, $key, $dtype, $c_shape, $raw);
        }
        $n_copied++;
        if (scalar(@{$c_shape}) == 2 && $key =~ /\.weight\z/x && !_is_multimodal_key($key)) {
            $has_unquantized_2d = 1;
        }
    }

    # Untie lm_head.weight in F16 when embed_tokens is quantized and lm_head was absent
    if ($embed_quantized && defined $embed_untied_entry) {
        my $raw = _read_raw_tensor($embed_untied_entry);
        my $wf  = _raw_to_float_pdl($raw, $embed_untied_entry->{dtype}, $embed_untied_entry->{shape});
        my $f16 = to_fp16($wf);
        _write_entry_pdl($dfh, \%out_header, \$offset, 'lm_head.weight', 'F16', $f16);
        $has_unquantized_2d = 1;
        $config->{tie_word_embeddings} = JSON::PP::false;
        if (ref($config->{text_config}) eq 'HASH') {
            $config->{text_config}{tie_word_embeddings} = JSON::PP::false;
        }
    }

    close $dfh or croak "Failed closing '$tmp_data': $!";

    $out_header{'__metadata__'} = { format => 'pt' };
    my $json_bytes = JSON::PP->new->utf8->canonical->encode(\%out_header);
    my $out_st     = File::Spec->catfile($output_dir, 'model.safetensors');
    open my $ofh, '>:raw', $out_st or croak "Cannot open '$out_st': $!";
    print {$ofh} pack('Q<', length($json_bytes)) or croak "Header length write failed: $!";
    print {$ofh} $json_bytes or croak "Header write failed: $!";

    open my $ifh, '<:raw', $tmp_data or croak "Cannot reopen '$tmp_data': $!";
    my $buf;
    while (my $n = read($ifh, $buf, 8 * 1024 * 1024)) {
        print {$ofh} $buf or croak "Payload copy failed: $!";
    }
    close $ifh;
    close $ofh or croak "Failed closing '$out_st': $!";
    unlink $tmp_data;

    my %algos_seen = map { $_->{quant_algo} => 1 } values %quantized_layers;
    my @algo_list  = sort keys %algos_seen;
    my $top_algo   = (scalar(@algo_list) > 1 || (scalar(@algo_list) == 1 && $has_unquantized_2d))
        ? 'MIXED_PRECISION'
        : ($algo_list[0] // 'NONE');

    my $quant_cfg = {
        quant_algo          => $top_algo,
        kv_cache_quant_algo => undef,
        quantized_layers    => \%quantized_layers,
    };

    if (%quantized_layers) {
        my $hf_qcfg = {
            producer => {
                name    => 'PDL::ML::Quantize',
                version => $VERSION,
            },
            quantization => $quant_cfg,
        };
        _spew_json(File::Spec->catfile($output_dir, 'hf_quant_config.json'), $hf_qcfg);
        $config->{quantization_config} = $quant_cfg;
    }

    _spew_json(File::Spec->catfile($output_dir, 'config.json'), $config, $config_floats);

    for my $fname (@COPY_FILES) {
        my $src = File::Spec->catfile($model_dir, $fname);
        if (-f $src) {
            copy($src, File::Spec->catfile($output_dir, $fname))
                or croak "Failed copying '$src': $!";
        }
    }

    return {
        output_dir       => $output_dir,
        quant_algo       => $top_algo,
        quantized_layers => $n_quantized,
        copied_tensors   => $n_copied,
        total_bytes      => $offset,
    };
}

1;

__END__

=head1 NAME

PDL::ML::Quantize::Checkpoint - Stream-quantize HuggingFace Safetensors checkpoints into ModelOpt layout

=head1 SYNOPSIS

    use PDL::ML::Quantize::Checkpoint qw(quantize_checkpoint);

    my $res = quantize_checkpoint(
        model_dir                    => '/path/to/hf-model',
        output_dir                   => '/path/to/quantized-model',
        quantization                 => 'int4_awq', # or nvfp4, fp8, fp16
        group_size                   => 128,
        token_embedding_quantization => 'fp8',
        ple_embedding_quantization   => 'fp8',
        keep_down_proj_fp16          => 1,
    );

=head1 DESCRIPTION

Streams tensors one at a time from a single-file or sharded HuggingFace
Safetensors checkpoint (C<model.safetensors> or
C<model.safetensors.index.json>), quantizes linear weights to ModelOpt-compatible
C<W4A16_AWQ>, C<NVFP4>, or C<FP8> layouts (and optional C<FP8> token/PLE
embeddings with automatic C<lm_head.weight> untying), and writes
C<model.safetensors>, C<hf_quant_config.json>, and an updated C<config.json>
suitable for TensorRT Edge-LLM.

=head1 FUNCTIONS

=head2 quantize_checkpoint

=for ref

C<quantize_checkpoint> in L<PDL::ML::Quantize::Checkpoint> (Stream-quantize HuggingFace Safetensors checkpoints into ModelOpt layout).

=cut
