package App::Greple::xlate::llm::terra;

our $VERSION = "2.04";

=encoding utf-8

=head1 NAME

App::Greple::xlate::llm::terra - GPT-6.1 Terra translation engine for xlate

=head1 SYNOPSIS

    xlate -t JA file.txt
    greple -Mxlate --xlate-engine=terra --xlate --xlate-to=JA .+ file.txt

=head1 DESCRIPTION

This is the default engine for C<xlate> and F<XLATE.mk>. It uses
C<gpt-6.1-terra> through the C<llm> command with low reasoning effort,
low verbosity and a default batch size of 3000 characters. It supports
context-aware retranslation via B<--xlate-context-window>.

Use C<llm models -m gpt-6.1-terra --options> to check model support
(e.g. C<llm 0.38>). Set C<OPENAI_API_KEY> or run C<llm keys set openai>.

Translations are cached in F<FILE.xlate-terra-LANG.json>.
Use C<xlate -e gpt5> to continue using GPT-5.6 Terra and its cache.

=head1 SEE ALSO

L<App::Greple::xlate>, L<App::Greple::xlate::llm>,
L<https://developers.openai.com/api/docs/models/gpt-6.1-terra>

=cut

use v5.14;
use strict;
use warnings;
use App::Greple::xlate::llm;

App::Greple::xlate::llm::register_engine(__PACKAGE__,
    model   => 'gpt-6.1-terra',
    options => [ [ reasoning_effort => 'low' ],
                 [ verbosity        => 'low' ] ],
);

1;

__DATA__
