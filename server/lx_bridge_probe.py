"""Integration probe using a synthetic HTTP response, never a real source."""
import io
import json
import sys
from .lx_metadata_transport import request_metadata
from .lx_network_policy import Endpoint

class Response(io.BytesIO):
    status=200
    headers={"Content-Type":"application/json"}

class Connection:
    def __init__(self,host,address,timeout):
        assert host=="metadata.example.invalid" and address=="1.1.1.1"
    def request(self,method,path,body=None,headers=None):
        assert method=="GET" and path=="/fixture" and body is None
    def getresponse(self):
        return Response(b'{"url":"https://audio.example.invalid/fixture.mp3"}')
    def close(self):
        pass

def main():
    opts=json.load(sys.stdin)
    if opts["url"]=="https://commons.wikimedia.org/w/api.php?action=query&format=json&prop=imageinfo&iiprop=url%7Cmime&titles=File%3ABach_Cello_Suite_1_Prelude_%28BWV_1007%29_Played_by_Chris.ogg":
        result=request_metadata(opts["url"],"GET",[Endpoint("commons.wikimedia.org","/w/api.php")])
        print(json.dumps(result))
        return
    if opts["url"]=="https://api.github.com/repos/any-listen/any-listen-extension-lx-api-source-loader":
        result=request_metadata(opts["url"],str(opts.get("method") or "GET").upper(),
            [Endpoint("api.github.com","/repos/any-listen/any-listen-extension-lx-api-source-loader")])
        print(json.dumps(result))
        return
    result=request_metadata(opts["url"],str(opts.get("method") or "GET").upper(),
        [Endpoint("metadata.example.invalid","/fixture")],
        resolve=lambda *args,**kwargs:[(2,1,6,"",("1.1.1.1",443))],
        connection=Connection)
    print(json.dumps(result))

if __name__=="__main__":
    main()
