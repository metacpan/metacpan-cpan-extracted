package PETSGI::App::Conference;
use strict;
use warnings;
use parent 'PETSGI::App::Demo';
use PETSGI::App::Files;
use PETSGI::Materializer::File;
use PETSGI::Page qw(page text text_file);

sub new {
    my ($class, %args) = @_;
    my $template = delete $args{template} or die "template required\n";
    my $root = delete $args{root} or die "program root required\n";
    my $cache = delete $args{cache};
    my $max = delete $args{cache_max_entries} || 0;
    my $self = $class->SUPER::new(
        %args,
        fallback => PETSGI::App::Files->new(
            root => $root, profile => 'petdisk-max', read_only => 1,
        ),
        ($cache ? (materializer => PETSGI::Materializer::File->new(root => $cache, ttl => 120, max_entries=>$max)) : ()),
    );
    $self->view(name => 'HELLO.PRG', render => sub {
        return page {
            text 'HELLO FROM PETSGI!';
            text 'POWERED BY PERL PETSGI';
        };
    });
    $self->view(name => 'ABOUT.PRG', render => sub {
        my ($ctx) = @_;
        return page { text_file $template, target => $ctx->target->id; };
    });
    # Example extension using only the public view and Page APIs.
    $self->view(name => 'BIRTHDAY.PRG', render => sub {
        return page {
            text 'HAPPY BIRTHDAY, PERL!';
            text 'DECEMBER 18';
            text 'PERL GENERATES THIS PROGRAM.';
        };
    });
    return $self;
}
1;
