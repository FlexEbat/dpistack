"""Two offline UDP datagrams, inside GRE and an ERSPAN II mirror."""
from struct import pack

ethernet = bytes.fromhex("0200000000010200000000020800")


def ipv4(payload, proto, host):
    return pack("!BBHHHBBH4B4B", 69, 0, 20 + len(payload), 1, 0, 64, proto,
                0, 10, 0, 0, host, 10, 0, 0, 10) + payload


udp = pack("!HHHH", 9800, 9900, 12, 0) + b"test"
gre = bytes.fromhex("00000800") + ipv4(udp, 17, 1)
erspan = bytes.fromhex("100088be 00000001 10000001 00000000") + ethernet + ipv4(udp, 17, 2)
with open("sample.pcap", "wb") as out:
    out.write(pack("<IHHIIII", 0xA1B2C3D4, 2, 4, 0, 0, 65535, 1))
    for i, body in enumerate((gre, erspan)):
        frame = ethernet + ipv4(body, 47, 20 + i)
        out.write(pack("<IIII", 1700000000 + i, 0, len(frame), len(frame)) + frame)
