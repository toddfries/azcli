package Azure::Network::NSG;
use strict;
use warnings;
use Azure::Http;
use Carp qw(croak);

our $API = '2023-09-01';

sub list_subscription {
    my ($token, $sub) = @_;
    croak "subscription required" unless $sub;
    my $url = "https://management.azure.com/subscriptions/$sub/providers/Microsoft.Network/networkSecurityGroups?api-version=$API";
    return Azure::Http::get_all_pages($url, $token);
}

sub list_rg {
    my ($token, $sub, $rg) = @_;
    my $url = "https://management.azure.com/subscriptions/$sub/resourceGroups/$rg/providers/Microsoft.Network/networkSecurityGroups?api-version=$API";
    return Azure::Http::get_all_pages($url, $token);
}

sub get {
    my ($token, $sub, $rg, $name) = @_;
    my $url = "https://management.azure.com/subscriptions/$sub/resourceGroups/$rg/providers/Microsoft.Network/networkSecurityGroups/$name?api-version=$API";
    return Azure::Http::get_json($url, $token);
}

sub filter_location {
    my ($nsgs, $location) = @_;
    return $nsgs unless defined $location && length $location;
    my $want = lc $location;
    $want =~ s/\s+//g;
    return [ grep { my $l = lc($_->{location} // ''); $l =~ s/\s+//g; $l eq $want } @$nsgs ];
}

1;
