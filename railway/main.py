# Sri Keyan Music API
# Python backend for Tamil music streaming

import asyncio
import os
import sys
import json
import logging
import shutil
import imageio_ffmpeg
from ytmusicapi import YTMusic
from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import StreamingResponse

# Configure yt-dlp to use imageio-ffmpeg
ffmpeg_path = imageio_ffmpeg.get_ffmpeg_exe()
os.environ["PATH"] = os.path.dirname(ffmpeg_path) + os.pathsep + os.environ.get("PATH", "")

logging.basicConfig(level=logging.INFO)
logger = logging.getLogger(__name__)
logger.info(f"FFmpeg path: {ffmpeg_path}")

headers = None
headers_json = os.environ.get("YT_HEADERS", "")
if headers_json:
    try:
        headers = json.loads(headers_json)
        logger.info("Loaded headers from environment variable")
    except Exception as e:
        logger.error(f"Failed to parse headers from env: {e}")

if not headers:
    auth_file = os.path.join(os.path.dirname(__file__), "headers_auth.json")
    if os.path.exists(auth_file):
        try:
            with open(auth_file, "r") as f:
                headers = json.load(f)
            logger.info("Loaded headers from secret file")
        except Exception as e:
            logger.error(f"Failed to load headers file: {e}")
    else:
        logger.warning("No headers_auth.json file found")

if headers:
    logger.info("Initializing YTMusic with auth")
    ytmusic = YTMusic(auth=headers)
else:
    logger.info("Initializing YTMusic without auth")
    ytmusic = YTMusic()

app = FastAPI()

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)

@app.get("/")
async def root():
    return {"message": "Sri Keyan Music API", "status": "running"}

@app.get("/check")
async def check():
    return {"status": "connected", "hasHeaders": headers is not None}

@app.get("/debug")
async def debug():
    auth_file = os.path.join(os.path.dirname(__file__), "headers_auth.json")
    return {
        "hasHeaders": headers is not None,
        "headersFromEnv": bool(os.environ.get("YT_HEADERS", "")),
        "authFileExists": os.path.exists(auth_file),
        "authFilePath": auth_file,
    }

@app.get("/search")
async def search(q: str = ""):
    try:
        results = ytmusic.search(q, filter="songs", limit=20)
        songs = []
        for r in results:
            if r.get("resultType") == "song":
                thumbnail = r.get("thumbnails", [{}])[-1].get("url", "") if r.get("thumbnails") else ""
                if "lh3.googleusercontent.com" in thumbnail:
                    video_id = r.get("videoId", "")
                    thumbnail = f"https://img.youtube.com/vi/{video_id}/mqdefault.jpg"
                songs.append({
                    "id": r.get("videoId", ""),
                    "title": r.get("title", "Unknown"),
                    "artist": ", ".join([a.get("name", "") for a in r.get("artists", [])]),
                    "album": r.get("album", {}).get("name", "") if isinstance(r.get("album"), dict) else str(r.get("album", "")),
                    "duration": r.get("duration", ""),
                    "thumbnail": thumbnail,
                    "videoId": r.get("videoId", ""),
                })
        return songs
    except Exception as e:
        return {"error": str(e)}

@app.get("/result")
@app.get("/result/")
async def result(query: str = ""):
    return await search(q=query)

@app.get("/home")
async def home():
    try:
        logger.info("Fetching home data...")
        charts = ytmusic.get_home(limit=20)
        all_songs = []
        
        if not charts:
            return []
        
        for section in charts:
            for item in section.get("contents", []):
                if not isinstance(item, dict):
                    continue
                
                video_id = item.get("videoId")
                if not video_id:
                    continue
                
                title = item.get("title", "Unknown")
                
                artists = item.get("artists", [])
                if isinstance(artists, list):
                    artist = ", ".join([a.get("name", "") for a in artists if isinstance(a, dict)])
                else:
                    artist = str(artists) if artists else "Unknown Artist"
                
                album = item.get("album", {})
                if isinstance(album, dict):
                    album = album.get("name", "")
                else:
                    album = str(album) if album else ""
                
                thumbnails = item.get("thumbnails", [])
                thumbnail = ""
                if thumbnails:
                    for thumb in thumbnails:
                        if isinstance(thumb, dict) and thumb.get("url"):
                            thumbnail = thumb["url"]
                            break
                
                if "lh3.googleusercontent.com" in thumbnail and video_id:
                    thumbnail = f"https://img.youtube.com/vi/{video_id}/mqdefault.jpg"
                
                if video_id and title:
                    all_songs.append({
                        "id": video_id,
                        "title": title,
                        "artist": artist,
                        "album": album,
                        "thumbnail": thumbnail,
                        "videoId": video_id,
                    })
        
        logger.info(f"Returning {len(all_songs)} songs")
        return all_songs[:20]
    except Exception as e:
        return {"error": str(e)}

@app.get("/playlist/{playlist_id}")
async def get_playlist(playlist_id: str):
    try:
        playlist = ytmusic.get_playlist(playlist_id, limit=50)
        tracks = playlist.get("tracks", [])
        songs = []
        for track in tracks:
            video_id = track.get("videoId", "")
            thumbnail = track.get("thumbnails", [{}])[-1].get("url", "") if track.get("thumbnails") else ""
            if "lh3.googleusercontent.com" in thumbnail and video_id:
                thumbnail = f"https://img.youtube.com/vi/{video_id}/mqdefault.jpg"
            songs.append({
                "id": video_id,
                "title": track.get("title", "Unknown"),
                "artist": ", ".join([a.get("name", "") for a in track.get("artists", [])]),
                "album": track.get("album", {}).get("name", "") if isinstance(track.get("album"), dict) else str(track.get("album", "")),
                "duration": track.get("duration", ""),
                "thumbnail": thumbnail,
                "videoId": video_id,
            })
        return songs
    except Exception as e:
        return {"error": str(e)}

@app.get("/stream/{video_id}")
async def stream(video_id: str):
    try:
        url = f"https://www.youtube.com/watch?v={video_id}"
        
        proc = await asyncio.create_subprocess_exec(
            sys.executable, "-m", "yt_dlp", "--no-warnings", "-f", "bestaudio[ext=m4a]/bestaudio",
            "-o", "-", url,
            stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.PIPE,
        )
        
        from fastapi.responses import StreamingResponse
        
        async def generate():
            while True:
                try:
                    chunk = await asyncio.wait_for(proc.stdout.read(65536), timeout=60)
                    if not chunk:
                        break
                    yield chunk
                except asyncio.TimeoutError:
                    break
            await proc.wait()
        
        return StreamingResponse(
            generate(),
            media_type="audio/mp4",
            headers={"Content-Disposition": f'inline; filename="{video_id}.m4a"'}
        )
    except Exception as e:
        logger.error(f"Stream error: {e}")
        return {"error": str(e)}

@app.get("/lyrics")
async def get_lyrics(video_id: str = ""):
    try:
        result = ytmusic.get_lyrics(video_id)
        return {"lyrics": result.get("lyrics", "") if isinstance(result, dict) else str(result)}
    except Exception:
        return {"lyrics": "Lyrics not available"}

@app.get("/charts")
async def get_charts():
    try:
        charts = ytmusic.get_charts("in")
        songs = []
        for track in charts.get("songChart", {}).get("tracks", [])[:20]:
            video_id = track.get("videoId", "")
            thumbnail = track.get("thumbnails", [{}])[-1].get("url", "") if track.get("thumbnails") else ""
            if "lh3.googleusercontent.com" in thumbnail and video_id:
                thumbnail = f"https://img.youtube.com/vi/{video_id}/mqdefault.jpg"
            songs.append({
                "id": video_id,
                "title": track.get("title", "Unknown"),
                "artist": ", ".join([a.get("name", "") for a in track.get("artists", [])]),
                "thumbnail": thumbnail,
                "videoId": video_id,
            })
        return songs
    except Exception as e:
        return {"error": str(e)}

if __name__ == "__main__":
    import uvicorn
    uvicorn.run(app, host="0.0.0.0", port=int(os.environ.get("PORT", 10000)))
