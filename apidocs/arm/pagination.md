# pagination
ARM list: body.value[] + optional body.nextLink (full URL)
loop GET nextLink with same Bearer until no nextLink
page size not always controllable
