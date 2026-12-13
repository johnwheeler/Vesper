#!/usr/bin/env python3
"""Independent SMF reader for Vesper acceptance checks. Uses only the Python standard library."""
import collections
import json
import pathlib
import struct
import sys

def parse(path):
    data = memoryview(pathlib.Path(path).read_bytes())
    assert len(data) >= 14
    header = struct.unpack(">4sIHHH",data[:14])
    count = header[3]
    assert header == (b"MThd",6,1,count,960) and count >= 1,header
    offset = 14
    result = dict(notes=[],tracks=[],markers=[],ends=[],tempo=0,meter=[])
    for track in range(count):
        magic, size = struct.unpack_from(">4sI",data,offset)
        assert magic==b"MTrk"
        offset += 8
        limit = offset+size
        assert limit <= len(data)
        pending = collections.defaultdict(collections.deque)
        def byte():
            nonlocal offset
            assert offset<limit
            b = data[offset]
            offset+=1
            return b
        def read_varint():
            value=0
            for _ in range(4):
                b=byte()
                value=(value<<7)|(b&127)
                if b<128:return value
            raise ValueError("long VLQ")
        tick=0
        status=None
        while offset<limit:
            tick += read_varint()
            if data[offset]>=128: status=byte()
            if status==255:
                meta=byte()
                n=read_varint()
                payload=bytes(data[offset:offset+n]); offset+=n
                if meta==0x03:result["tracks"].append(payload.decode())
                if meta==0x51:
                    assert track==0 and n==3
                    result["tempo"]=int.from_bytes(payload,"big")
                if meta==0x58:
                    assert track==0 and n==4
                    result["meter"]=list(payload)
                if meta==0x06:
                    assert track==0
                    result["markers"].append([tick,payload.decode()])
                if meta==0x2f:
                    assert n==0 and offset==limit and not any(pending.values())
                    result["ends"].append(tick)
                status=None
            else:
                assert status and (status>>4) in (8,9) and track>0
                channel=(status&15)+1
                note,velocity=byte(),byte()
                assert 1<=channel<=16 and 0<=note<128 and velocity<128
                key=(channel,note)
                if (status>>4)==9 and velocity:
                    pending[key].append((tick,velocity))
                else:
                    start,v=pending[key].popleft()
                    assert tick>start
                    result["notes"].append([track,channel,note,v,start,tick])
    assert offset==len(data) and len(result["ends"])==count and len(set(result["ends"]))==1
    assert result["tracks"][0]=="Conductor" and len(result["tracks"])==count
    assert result["meter"]==[4,2,24,8]
    result["notes"].sort()
    return result

if __name__=="__main__":
    info=parse(sys.argv[1])
    if "--json" in sys.argv:
        print(json.dumps(info))
    else:
        print("%s: type 1, 960 PPQ, %s tracks, %s notes, %s ticks, sections %s" %
              (sys.argv[1],len(info["tracks"]),len(info["notes"]),info["ends"][0],info["markers"]))
