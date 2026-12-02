# resources inventory
pin: 2021-04-01 (Azure::Resources $API)
GET /subscriptions/{sub}/resources?api-version=
GET /subscriptions/{sub}/resourceGroups/{rg}/resources?api-version=
nextLink pages. each item is id, name, type, location, tags. not the full resource document.
exact type server $filter: resourceType eq 'Microsoft.Compute/disks'
location $filter: location eq 'eastus'
namespace (Microsoft.Network, no slash) is client-side after the full page loop.
quote in a filter value is rejected.
azcli resource list [--rg] [--type TYPE|PREFIX] [--location] [--name]
azcli network list with no --kind is this list filtered to Microsoft.Network.
not Resource Graph. not data-plane objects (blobs, keys).
