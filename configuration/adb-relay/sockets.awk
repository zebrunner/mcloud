# The listening TCP sockets of /proc/net/tcp and /proc/net/tcp6 (stdin), a line per socket: `<port> <inode> <address>`
# (listening_sockets of adb-relay.sh); the port and the address are hex there. The address is the dotted IPv4 one (also
# of an IPv4-mapped address of tcp6), `*` for every address (0.0.0.0, ::), `v6` for another IPv6 one. mawk and BSD awk
# run it (no strtonum).

# hex <text>: the number of a hex text, -1 for another text
function hex(text, k, n, digit) {
  n = 0
  for (k = 1; k <= length(text); k++) {
    digit = index("0123456789ABCDEF", toupper(substr(text, k, 1))) - 1
    if (digit < 0) return -1
    n = n * 16 + digit
  }
  return n
}
# address <hex>: the address of a local address of the kernel, the 32-bit words in the byte order of the host (little
# endian on x86 and ARM)
function address(text) {
  if (length(text) == 32) {
    if (text ~ /^0+$/) return "*"
    if (toupper(substr(text, 1, 24)) != "0000000000000000FFFF0000") return "v6"
    text = substr(text, 25)
  }
  if (text ~ /^0+$/) return "*"
  return hex(substr(text, 7, 2)) "." hex(substr(text, 5, 2)) "." hex(substr(text, 3, 2)) "." hex(substr(text, 1, 2))
}
# the state 0A is LISTEN; the local address is <address>:<port>
$4 == "0A" {
  split($2, local, ":")
  print hex(local[2]), $10, address(local[1])
}
