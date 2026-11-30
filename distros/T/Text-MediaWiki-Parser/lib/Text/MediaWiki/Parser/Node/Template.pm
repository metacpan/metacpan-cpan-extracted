package Text::MediaWiki::Parser::Node::Template;

# Copyright (C) 2012-2025 Ben Kurtovic <ben.kurtovic@gmail.com>
# Copyright (C) 2026 Valerii Dundukov aka chicagoist <le.legioner@gmail.com>
#
# MIT licensed; see LICENSE in the distribution root.

use strict;
use warnings;
use utf8;

use parent 'Text::MediaWiki::Parser::Node';
use Text::MediaWiki::Parser::Wikicode;
use Text::MediaWiki::Parser::Node::Parameter;
use Text::MediaWiki::Parser::Node::Text;

our $VERSION = '0.003';

sub new {
    my ($class, %args) = @_;
    return bless {
        name   => Text::MediaWiki::Parser::Wikicode->coerce($args{name}),
        params => $args{params} || [],
    }, $class;
}

sub name {
    my $self = shift;
    $self->{name} = Text::MediaWiki::Parser::Wikicode->_parse_anything( $_[0] )
      if @_;
    return $self->{name};
}

sub params { $_[0]{params} }

sub has {
    my ($self, $name, %opts) = @_;
    my $target = _trim( ref $name ? $name->to_str : "$name" );
    for my $param (@{ $self->{params} }) {
        next unless _trim( $param->name->to_str ) eq $target;
        next if $opts{ignore_empty} && !length _trim( $param->value->to_str );
        return 1;
    }
    return 0;
}

sub get {
    my ($self, $name, %opts) = @_;
    my $target = _trim( ref $name ? $name->to_str : "$name" );
    for my $param (reverse @{ $self->{params} }) {
        return $param if _trim( $param->name->to_str ) eq $target;
    }
    return $opts{default} if exists $opts{default};
    die "no parameter named '$target'\n";
}

sub add {
    my ($self, $name, $value, %opts) = @_;

    my $class = 'Text::MediaWiki::Parser::Wikicode';
    $name  = $class->_parse_anything($name);
    $value = $class->_parse_anything($value);
    _surface_escape($value, '|');

    my $has_showkey = exists $opts{showkey} && defined $opts{showkey};
    my $preserve = exists $opts{preserve_spacing} ? $opts{preserve_spacing} : 1;

    if ($self->has($name)) {
        $self->remove($name, keep_field => 1);
        my $existing = $self->get($name);
        $existing->showkey( $opts{showkey} ) if $has_showkey;
        _surface_escape($value, '=') unless $existing->showkey;

        my @nodes = @{ $existing->value->nodes };
        if ($preserve && $existing->showkey) {
            for my $i (0, 1) {
                $nodes[$i] = undef
                  if !defined $nodes[$i] || !length $nodes[$i]->to_str;
            }
            $existing->value( _concat( $nodes[0], $value, $nodes[1] ) );
        }
        else {
            $existing->value($value);
        }
        return $existing;
    }

    my $showkey;
    if ($has_showkey) {
        $showkey = $opts{showkey} ? 1 : 0;
    }
    elsif (Text::MediaWiki::Parser::Node::Parameter->can_hide_key($name)) {
        my $int_name = int( $name->to_str );
        my %hidden;
        for my $param (@{ $self->{params} }) {
            next if $param->showkey;
            $hidden{ int( $param->name->to_str ) } = 1;
        }
        my $expected = 1;
        $expected++ while $hidden{$expected};
        $showkey = $expected == $int_name ? 0 : 1;
    }
    else {
        $showkey = 1;
    }
    _surface_escape($value, '=') unless $showkey;

    if ($preserve && $showkey) {
        my ($before_n, $after_n) = $self->_get_spacing_conventions(1);
        my ($before_v, $after_v) = $self->_get_spacing_conventions(0);
        $name  = _concat($before_n, $name,  $after_n);
        $value = _concat($before_v, $value, $after_v);
    }

    my $param = Text::MediaWiki::Parser::Node::Parameter->new(
        name    => $name,
        value   => $value,
        showkey => $showkey,
    );

    if ($opts{before}) {
        die "cannot set both 'before' and 'after'\n" if $opts{after};
        my $anchor = ref $opts{before}
          ? $opts{before}
          : $self->get( $opts{before} );
        my $index = $self->_param_index($anchor);
        splice @{ $self->{params} }, $index, 0, $param;
    }
    elsif ($opts{after}) {
        my $anchor = ref $opts{after}
          ? $opts{after}
          : $self->get( $opts{after} );
        my $index = $self->_param_index($anchor);
        splice @{ $self->{params} }, $index + 1, 0, $param;
    }
    else {
        push @{ $self->{params} }, $param;
    }

    return $param;
}

sub remove {
    my ($self, $param, %opts) = @_;
    my $keep = $opts{keep_field} ? 1 : 0;

    if (ref $param && $param->isa('Text::MediaWiki::Parser::Node::Parameter')) {
        $self->_remove_exact($param, $keep);
        return;
    }

    my $name   = _trim( ref $param ? $param->to_str : "$param" );
    my $params = $self->{params};
    my @to_remove;
    my $removed = 0;

    for my $i (0 .. $#$params) {
        my $par = $params->[$i];
        next unless _trim( $par->name->to_str ) eq $name;

        if ($keep) {
            if ($self->_should_remove($i, $name)) {
                push @to_remove, $i;
            }
            else {
                _blank_param_value( $par->value );
                $keep = 0;
            }
        }
        else {
            $self->_fix_dependent_params($i);
            push @to_remove, $i;
        }
        $removed = 1;
    }

    die "no parameter named '$name'\n" unless $removed;
    splice @$params, $_, 1 for reverse @to_remove;
}

sub _param_index {
    my ($self, $param) = @_;
    my $text   = $param->to_str;
    my $params = $self->{params};
    for my $i (0 .. $#$params) {
        return $i if $params->[$i]->to_str eq $text;
    }
    die "parameter not found in template\n";
}

sub _remove_exact {
    my ($self, $needle, $keep) = @_;
    my $params = $self->{params};
    for my $i (0 .. $#$params) {
        next unless $params->[$i] == $needle;
        if ($keep) {
            _blank_param_value( $needle->value );
        }
        else {
            $self->_fix_dependent_params($i);
            splice @$params, $i, 1;
        }
        return;
    }
    die "parameter not found in template\n";
}

sub _should_remove {
    my ($self, $index, $name) = @_;
    my $params = $self->{params};
    return 0 unless $params->[$index]->showkey;
    for my $i ($index + 1 .. $#$params) {
        my $param = $params->[$i];
        return 1
          if !$param->showkey && _trim( $param->name->to_str ) eq $name;
    }
    return 0;
}

sub _fix_dependent_params {
    my ($self, $index) = @_;
    my $params = $self->{params};
    return if $params->[$index]{showkey};
    for my $i ($index + 1 .. $#$params) {
        $params->[$i]{showkey} = 1 unless $params->[$i]{showkey};
    }
    return;
}

sub _blank_param_value {
    my ($value) = @_;
    my $text = $value->to_str;
    my ($before, $after);
    if ( length $text && $text =~ /\A\s*\z/ ) {
        ( $before, $after ) = ( '', $text );
    }
    else {
        $text =~ /\A(\s*).*?(\s*)\z/s;
        ( $before, $after ) = ( $1, $2 );
    }
    $value->{nodes} = [
        Text::MediaWiki::Parser::Node::Text->new($before),
        Text::MediaWiki::Parser::Node::Text->new($after),
    ];
    return;
}

sub _get_spacing_conventions {
    my ($self, $use_names) = @_;
    my (%before, %after, @before_order, @after_order);

    for my $param (@{ $self->{params} }) {
        next unless $param->showkey;
        my $component = $use_names
          ? $param->name->to_str
          : $param->value->to_str;

        my ($head, $tail) = $component =~ /\A(\s*).*?(\s*)\z/s;
        if ( !$use_names
            && length $component
            && $component =~ /\A\s*\z/
            && index( $head, "\n" ) >= 0 )
        {
            my ( $first, $rest ) = split /\n/, $head, 2;
            $head = $first;
            $tail = "\n" . ( defined $rest ? $rest : '' );
        }

        push @before_order, $head unless exists $before{$head};
        push @after_order,  $tail unless exists $after{$tail};
        $before{$head}++;
        $after{$tail}++;
    }

    return (
        _select_theory( \%before, \@before_order ),
        _select_theory( \%after,  \@after_order ),
    );
}

sub _select_theory {
    my ($theories, $order) = @_;
    return undef unless @$order;

    my ( $sum, $best ) = ( 0, -1 );
    for my $key (@$order) {
        my $count = $theories->{$key};
        $sum  += $count;
        $best = $count if $count > $best;
    }
    return undef unless $best / $sum > 0.5;
    for my $key (@$order) {
        return $key if $theories->{$key} == $best;
    }
    return undef;
}

sub _surface_escape {
    my ($code, $char) = @_;
    my $replacement = '&#' . ord($char) . ';';
    my @nodes = @{ $code->nodes };
    for my $node (@nodes) {
        next unless $node->isa('Text::MediaWiki::Parser::Node::Text');
        my $text = $node->to_str;
        next unless index( $text, $char ) >= 0;
        $text =~ s/\Q$char\E/$replacement/g;
        $code->replace( $node, $text );
    }
    return;
}

sub _concat {
    my @parts = @_;
    my @nodes;
    for my $part (@parts) {
        my $code = Text::MediaWiki::Parser::Wikicode->_parse_anything($part);
        push @nodes, @{ $code->nodes };
    }
    return Text::MediaWiki::Parser::Wikicode->new(\@nodes);
}

sub _trim {
    my ($text) = @_;
    $text =~ s/\A\s+//;
    $text =~ s/\s+\z//;
    return $text;
}

sub containers {
    my $self = shift;
    my @lists = ($self->{name});
    push @lists, @{ $_->containers } for @{ $self->{params} };
    return \@lists;
}

sub to_str {
    my $self = shift;
    my $name = $self->{name}->to_str;
    return '{{' . $name . '}}' unless @{ $self->{params} };
    return '{{' . $name . '|'
        . join('|', map { $_->to_str } @{ $self->{params} }) . '}}';
}

sub children {
    my $self = shift;
    my @children = @{ $self->{name}->nodes };
    for my $param (@{ $self->{params} }) {
        push @children, $param->children->@*;
    }
    return \@children;
}

# Templates render to nothing unless the caller asked for their parameters.
sub strip_code {
    my ($self, %opts) = @_;
    return undef unless $opts{keep_template_params};
    my @parts;
    for my $param (@{ $self->{params} }) {
        my $part = $param->{value}->strip_code(%opts);
        push @parts, $part if defined $part && length $part;
    }
    return join ' ', @parts;
}

1;

__END__

=head1 NAME

Text::MediaWiki::Parser::Node::Template - A template transclusion

=head1 DESCRIPTION

C<{{foo|bar|baz=qux}}>: a name plus a list of
L<Text::MediaWiki::Parser::Node::Parameter> objects. A template renders to
nothing, unless C<keep_template_params> is passed to C<strip_code>.

=head2 Methods

=over 4

=item B<name>(I<$value>)

The template name as a C<Wikicode>. With an argument, replaces the name (the
value is parsed as wikicode) and returns the new name.

=back

=head2 Parameter methods

=over 4

=item B<has>(I<$name>, I<%options>)

True if the template has a parameter with that name. I<ignore_empty> skips
parameters whose value is empty.

=item B<get>(I<$name>, I<%options>)

Returns the last parameter with that name, since that is the one MediaWiki
reads. Dies if there is none, unless a I<default> was passed.

=item B<add>(I<$name>, I<$value>, I<%options>)

Adds a parameter and returns it. An existing parameter with the same name gets
the new value. Options: I<showkey> (default is to guess whether the key can be
hidden), I<before> and I<after> (a parameter or a name to insert next to), and
I<preserve_spacing> (default true). Pipes and, for hidden keys, equal signs in
the value are escaped as HTML entities so they cannot break the template.

=item B<remove>(I<$param>, I<%options>)

Removes a parameter by object or by name; with I<keep_field> the name stays and
the value is blanked. Removing a hidden parameter makes the following hidden
keys visible, so C<{{foo|a|b}}> minus the first parameter becomes
C<{{foo|2=b}}>.

=back

=head1 EXAMPLES

    my $code = Text::MediaWiki::Parser::parse('{{foo|a=1}}');
    my ($template) = $code->filter_templates;

    $template->add('b', '2');   # {{foo|a=1|b=2}}
    $template->remove('a');     # {{foo|b=2}}

    print $template->to_str;

=head1 LICENSE

MIT. Ported from mwparserfromhell, copyright (C) 2012-2025 Ben Kurtovic.

=cut
