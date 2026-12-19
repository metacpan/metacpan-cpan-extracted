package PETSGI::Adapter::X16Files;
use strict;
use warnings;
use PETSGI;
use PETSGI::Request;
use PETSGI::Reader qw(reader_menu);
use PETSGI::Page qw(page text menu back);
use Digest::SHA qw(sha256_hex);

# Translate X16 loader page tokens to normalized application operations.
sub pages {
    my ($app) = @_;
    my $request = sub {
        $app->call(PETSGI::Request->new(
            binding => 'serialcard', target => $app->target->id,
            fresh => 1, @_,
        ));
    };
    my $entries = sub {
        my $res = $request->(operation => 'DIRECTORY');
        return @{$res->entries};
    };
    my $token = sub { 'f_' . substr(sha256_hex($_[0]),0,24) };
    my $list = sub {
        my ($view) = @_;
        my @choices = map {
            my $size = $_->size ? $_->size . ' B' : 'GENERATED';
            [sprintf('%-20s %-5s %s', uc($_->name), $_->type, $size), $token->($_->name)]
        } $entries->();
        my $screen = reader_menu('PETSGI CONFERENCE DISK', \@choices, $view,
            sub { 'list_' . $_[0]{i} . '_' . ($_[0]{row} || 1) }, undef);
        if ($screen && $screen->{full_reader}) {
            push @{$screen->{controls}}, {key => 'R', label => 'Refresh', to => 'menu'};
        }
        return $screen;
    };
    return (
        minimum_loader => 4,
        hello => sub { page { text 'PETSGI FILES NEEDS LOADER 4'; } },
        menu => sub { $list->({i => 0, row => 1}) },
        resolve => sub {
            my ($name) = @_;
            return $list->({ i => 0+$1, row => 0+$2 }) if $name =~ /\Alist_(\d{1,5})_(\d{1,2})\z/;
            for my $entry ($entries->()) {
                next unless $token->($entry->name) eq $name;
                my $res = $request->(operation => 'READ', resource => $entry->name);
                return unless $res->status == 200;
                my $bytes = $res->body;
                if ($entry->type eq 'PRG') {
                    return page { text 'UNSUPPORTED X16 PROGRAM'; menu(B => ['BACK', back(page => 'menu')]); }
                        unless length($bytes) >= 8 && length($bytes) <= 38657 && substr($bytes,0,2) eq "\x01\x08";
                    # Registered views use the normal linked BASIC path. Reviewed
                    # standalone files may overwrite the resident loader.
                    return $entry->size ? {basic_stub => \$bytes} : \$bytes;
                }
                return page {
                    text uc($entry->name);
                    for my $line (split /\r?\n/, $bytes) {
                        $line =~ s/[^\x20-\x7e]/?/g;
                        text substr($line,0,70);
                    }
                    menu(B => ['BACK', back(page => 'menu')]);
                };
            }
            return;
        },
    );
}
sub run {
    my ($class, $app) = @_;
    return PETSGI->run_x16_pages(pages($app));
}
1;
