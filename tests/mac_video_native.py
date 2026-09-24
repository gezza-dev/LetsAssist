"""Generate real packet fixtures and check native hardware/software BGRA decoding."""
from pathlib import Path
import ctypes as C, os, subprocess, json, struct
root=Path(__file__).resolve().parents[1]
out=root/'artifacts/macos-arm64'; src=out/'ffmpeg-source'; fixtures=out/'video-fixtures'
fixtures.mkdir(exist_ok=True)
env=dict(os.environ,DYLD_LIBRARY_PATH=':'.join(str(p) for p in src.glob('lib*') if p.is_dir()))
def run(exe,args):
    r=subprocess.run([str(src/exe),*args],env=env,capture_output=True,timeout=60)
    if r.returncode: raise RuntimeError(r.stderr.decode()[-2000:])
    return r.stdout
w,h,count=640,360,24
raw=fixtures/'input.bgra'
with raw.open('wb') as f:
    for n in range(count):
        image=bytearray()
        for y in range(h):
            for x in range(w):
                color=[(30,30,220,255),(30,210,30,255),(210,30,30,255),(30,210,210,255)][(x>=w//2)+2*(y>=h//2)]
                if n*20 <= x < n*20+40 and 130 <= y < 230: color=(240,240,240,255)
                image.extend(color)
        f.write(image)
lib=C.CDLL(os.environ.get('LETSASSIST_TEST_VIDEO_LIBRARY',str(out/'video-runtime/libletsassist_video.dylib')))
U=C.c_uint32; V=C.c_void_p; I=C.c_int64
lib.la_mac_video_open.argtypes=[U,U,U,U,C.POINTER(V),V,U]
lib.la_mac_video_send.argtypes=[V,V,U,I]
lib.la_mac_video_receive.argtypes=[V,C.POINTER(V),C.POINTER(U),C.POINTER(U),C.POINTER(U),C.POINTER(I),C.POINTER(U)]
lib.la_mac_video_drain.argtypes=[V];lib.la_mac_video_close.argtypes=[V]
lib.la_mac_video_error.argtypes=[V];lib.la_mac_video_error.restype=C.c_char_p
assert lib.la_mac_video_abi()==1
for codec_id,codec in enumerate(['h264','hevc']):
    encoded=fixtures/f'video.{codec}'
    run('ffmpeg',['-v','error','-y','-f','rawvideo','-pixel_format','bgra','-video_size',f'{w}x{h}', '-framerate','24','-i',str(raw),'-vf','format=yuv420p','-c:v',codec+'_videotoolbox','-allow_sw','0','-g','1','-bf','0','-b:v','1500k','-frames:v',str(count),'-f',codec,str(encoded)])
    meta=json.loads(run('ffprobe',['-v','error','-show_packets','-show_entries','packet=pos,size,flags','-of','json',str(encoded)]))['packets']
    data=encoded.read_bytes(); packets=[data[int(p['pos']):int(p['pos'])+int(p['size'])] for p in meta]
    assert len(packets)==count
    with (fixtures/f'{codec}.packets').open('wb') as f:
        for n,(p,m) in enumerate(zip(packets,meta)):
            f.write(struct.pack('<IIQ',len(p),int('K' in m['flags']),n*1000//24));f.write(p)
    small=fixtures/f'small.{codec}'
    run('ffmpeg',['-v','error','-y','-f','rawvideo','-pixel_format','bgra','-video_size',f'{w}x{h}',
        '-framerate','24','-i',str(raw),'-vf','scale=320:180,format=yuv420p',
        '-c:v',codec+'_videotoolbox','-allow_sw','0','-g','1','-bf','0','-b:v','500k',
        '-frames:v',str(count),'-f',codec,str(small)])
    small_data=small.read_bytes()
    small_meta=json.loads(run('ffprobe',['-v','error','-show_packets','-show_entries','packet=pos,size,flags','-of','json',str(small)]))['packets']
    with (fixtures/f'{codec}-small.packets').open('wb') as f:
        for n,m in enumerate(small_meta):
            p=small_data[int(m['pos']):int(m['pos'])+int(m['size'])]
            f.write(struct.pack('<IIQ',len(p),int('K' in m['flags']),n*1000//24));f.write(p)
    ref_path=fixtures/f'{codec}-reference.bgra'
    run('ffmpeg',['-v','error','-y','-i',str(encoded),'-pix_fmt','bgra','-c:v','rawvideo','-f','rawvideo',str(ref_path)])
    reference=ref_path.read_bytes()
    for hw in [0,1]:
        handle=V(); error=C.create_string_buffer(256)
        assert lib.la_mac_video_open(codec_id,w,h,hw,C.byref(handle),error,256)==0,error.value
        frames=[]; timestamps=[]; hw_count=0
        def pull():
            global hw_count
            while True:
                pixels=V();width=U();height=U();stride=U();pts=I();hardware=U()
                r=lib.la_mac_video_receive(handle,C.byref(pixels),C.byref(width),C.byref(height),C.byref(stride),C.byref(pts),C.byref(hardware))
                assert r>=0,lib.la_mac_video_error(handle)
                if not r:return
                assert (width.value,height.value,stride.value)==(w,h,w*4)
                hw_count+=hardware.value
                frames.append(C.string_at(pixels,w*h*4))
                timestamps.append(pts.value)
        try:
            for n,p in enumerate(packets):
                r=lib.la_mac_video_send(handle,p,len(p),n*1000//24)
                if r==1:pull();r=lib.la_mac_video_send(handle,p,len(p),n*1000//24)
                assert r==0,lib.la_mac_video_error(handle)
                pull()
                # These streams have no B-frames. Every update must be usable
                # before the next packet, especially the final idle desktop.
                assert len(frames)==n+1,(codec,hw,'buffered desktop frame',n+1,len(frames))
                assert timestamps[-1]==n*1000//24,(codec,hw,'stale timestamp',timestamps[-1])
            pull()  # An idle receive must not need a new packet or stream drain.
            assert len(frames)==count and frames[-1]==reference[-w*h*4:]
            r=lib.la_mac_video_drain(handle)
            if r==1:pull();r=lib.la_mac_video_drain(handle)
            assert r==0;pull()
            result=b''.join(frames)
            assert len(frames)==count,(codec,hw,len(frames))
            assert hw_count==(count if hw else 0),(codec,hw_count)
            error_mean=sum(abs(a-b) for a,b in zip(result,reference))/len(reference)
            assert error_mean<3,(codec,hw,error_mean)
            assert all(a==255 for a in result[3::4])
            print(f'PASS {codec} hardware={hw}: {count} BGRA frames delivered without next-packet/drain delay, mean pixel difference={error_mean:.3f}')
        finally:lib.la_mac_video_close(handle)
handle=V();error=C.create_string_buffer(256)
assert lib.la_mac_video_open(0,0,h,1,C.byref(handle),error,256)<0 and not handle.value
assert lib.la_mac_video_open(0,9000,h,1,C.byref(handle),error,256)<0 and not handle.value
print('PASS invalid dimensions rejected')
