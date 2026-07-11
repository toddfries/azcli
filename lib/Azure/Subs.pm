package Azure::Subs;
use strict;
use warnings;
use Azure::Http;

sub list {
    my ($token) = @_;
    my $url = 'https://management.azure.com/subscriptions?api-version=2020-01-01';
    return Azure::Http::get_all_pages($url, $token);
}

1;
