// SPDX-License-Identifier: AGPL-3.0-only
// Standalone metadata-only adapter for music-lib; no audio URL or download calls.
// Upstream: https://github.com/guohuiyuan/music-lib
package main

import (
    "encoding/json"
    "fmt"
    "os"
    "regexp"
    "strconv"
    "strings"
    "unicode"
    "github.com/guohuiyuan/music-lib/model"
    "github.com/guohuiyuan/music-lib/netease"
    "github.com/guohuiyuan/music-lib/qq"
    "github.com/guohuiyuan/music-lib/kugou"
    "github.com/guohuiyuan/music-lib/kuwo"
)

type provider struct {
    name string
    search func(string)([]model.Playlist,error)
    songs func(string)([]model.Song,error)
}
var providers=map[string]provider{
    "wy":{"netease",netease.SearchAlbum,netease.GetAlbumSongs},
    "tx":{"qq",qq.SearchAlbum,qq.GetAlbumSongs},
    "kg":{"kugou",kugou.SearchAlbum,kugou.GetAlbumSongs},
    "kw":{"kuwo",kuwo.SearchAlbum,kuwo.GetAlbumSongs},
}
var identity=regexp.MustCompile("^[A-Za-z0-9_-]{1,128}$")
var numeric=regexp.MustCompile("^[1-9][0-9]{0,19}$")
var hashPattern=regexp.MustCompile("^[A-Fa-f0-9]{32}$")
func norm(s string) string {
    return strings.Map(func(r rune)rune{if unicode.IsLetter(r)||unicode.IsNumber(r){return unicode.ToLower(r)};return -1},s)
}
func convert(source string,p provider,a model.Playlist,s model.Song)(map[string]any,error){
    if s.Source!=p.name||strings.TrimSpace(s.Name)==""||strings.TrimSpace(s.Artist)==""{return nil,fmt.Errorf("invalid source or track text")}
    id:=s.ID
    albumID:=s.AlbumID
    if source=="kg"{id=s.Extra["audio_id"]}
    if source=="kw"{id=strings.TrimPrefix(id,"MUSIC_")}
    if !identity.MatchString(id)||(source!="tx"&&!numeric.MatchString(id)){return nil,fmt.Errorf("invalid song identity")}
    if albumID==""{albumID=a.ID}
    if source=="tx"&&s.Extra["album_mid"]!=""{albumID=s.Extra["album_mid"]}
    if !identity.MatchString(albumID){return nil,fmt.Errorf("invalid album identity")}
    album:=s.Album
    if strings.TrimSpace(album)==""{album=a.Name}
    if norm(album)==""{return nil,fmt.Errorf("missing album")}
    out:=map[string]any{"source":source,"sourceID":id,"kind":"song","title":s.Name,"artist":s.Artist,"album":album,"albumID":albumID,"duration":s.Duration,"lyricID":id}
    cover:=s.Cover
    if cover==""{cover=a.Cover}
    if strings.HasPrefix(cover,"https://")||strings.HasPrefix(cover,"http://"){out["artworkURL"]=cover}
    if source=="tx"{out["albumMid"]=albumID
        if v,err:=strconv.ParseInt(s.Extra["song_id"],10,64);err==nil&&v>0{out["songId"]=v}
        if v:=s.Extra["strMediaMid"];identity.MatchString(v){out["strMediaMid"]=v}
    }
    if source=="kg"{
        h:=s.Extra["hash"]
        if !hashPattern.MatchString(h){return nil,fmt.Errorf("missing Kugou hash")}
        out["hash"]=h
    }
    return out,nil
}
func run(source,keyword string,page,limit int)([]map[string]any,error){
    p,ok:=providers[source]
    if !ok||strings.TrimSpace(keyword)==""||len([]rune(keyword))>128||page<1||page>100||limit<1||limit>100{return nil,fmt.Errorf("invalid request")}
    albums,err:=p.search(keyword)
    if err!=nil{
        if strings.TrimSpace(err.Error())=="no albums found"{return []map[string]any{},nil}
        return nil,fmt.Errorf("album search failed: %w",err)
    }
    // Prefer exact album names when available; do not substitute ordinary song searches.
    exact:=[]model.Playlist{}
    for _,a:=range albums{if norm(a.Name)==norm(keyword){exact=append(exact,a)}}
    if len(exact)>0{albums=exact}
    if len(albums)>10{albums=albums[:10]}
    result:=[]map[string]any{}
    seen:=map[string]bool{}
    validAlbums:=0
    failed:=0
    end:=page*limit
    for _,a:=range albums{
        if a.Source!=p.name||!identity.MatchString(a.ID)||norm(a.Name)==""{failed++;continue}
        songs,err:=p.songs(a.ID)
        if err!=nil||len(songs)==0{failed++;continue}
        local:=[]map[string]any{}
        for _,s:=range songs{
            row,err:=convert(source,p,a,s)
            if err!=nil{continue}
            local=append(local,row)
        }
        if len(local)==0{failed++;continue}
        validAlbums++
        for _,row:=range local{
            id:=row["sourceID"].(string)
            if !seen[id]{seen[id]=true;result=append(result,row)}
        }
        if len(result)>=end{break}
    }
    if validAlbums==0&&failed>0{return nil,fmt.Errorf("album membership unavailable")}
    start:=(page-1)*limit
    if start>=len(result){return []map[string]any{},nil}
    if end>len(result){end=len(result)}
    return result[start:end],nil
}
func main(){
    if len(os.Args)!=5{fmt.Fprintln(os.Stderr,"usage: album-catalog platform keyword page limit");os.Exit(2)}
    page,e1:=strconv.Atoi(os.Args[3]);limit,e2:=strconv.Atoi(os.Args[4])
    if e1!=nil||e2!=nil{os.Exit(2)}
    rows,err:=run(os.Args[1],os.Args[2],page,limit)
    if err!=nil{fmt.Fprintln(os.Stderr,err);os.Exit(1)}
    if err=json.NewEncoder(os.Stdout).Encode(rows);err!=nil{os.Exit(1)}
}
