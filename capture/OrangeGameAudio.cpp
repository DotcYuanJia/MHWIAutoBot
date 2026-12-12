#define NOMINMAX
#include <windows.h>
#include <tlhelp32.h>
#include <mmdeviceapi.h>
#include <audioclient.h>
#include <audioclientactivationparams.h>
#include <wrl.h>
#include <wrl/implements.h>
#include <cstdio>
#include <cstdint>
#include <cwchar>
#include <cmath>
#include <vector>
#include <string>
#include <algorithm>
#include <stdexcept>

using namespace Microsoft::WRL;
constexpr UINT32 rate=48000, block=4;
struct Handle {
    HANDLE h=nullptr;
    explicit Handle(HANDLE x):h(x){}
    ~Handle(){if(h && h!=INVALID_HANDLE_VALUE)CloseHandle(h);}
    Handle(const Handle&)=delete;
};
struct File {
    FILE* fp=nullptr;
    ~File(){if(fp)fclose(fp);}
};
void ck(HRESULT hr,const char* where){if(FAILED(hr)){std::fprintf(stderr,"%s HRESULT 0x%08lx\n",where,(unsigned long)hr); throw std::runtime_error(where);}}
void need(bool ok,const char* where){if(!ok){std::fprintf(stderr,"%s (win32 %lu)\n",where,GetLastError());throw std::runtime_error(where);}}
int64_t qpc100(){static LARGE_INTEGER freq=[](){LARGE_INTEGER v{};QueryPerformanceFrequency(&v);return v;}();LARGE_INTEGER v{};QueryPerformanceCounter(&v);return (v.QuadPart/freq.QuadPart)*10000000+(v.QuadPart%freq.QuadPart)*10000000/freq.QuadPart;}
uint64_t filetime_now(){FILETIME f;GetSystemTimePreciseAsFileTime(&f);return (uint64_t(f.dwHighDateTime)<<32)|f.dwLowDateTime;}
bool has_child(DWORD pid){
    Handle snap(CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS,0));need(snap.h!=INVALID_HANDLE_VALUE,"snapshot");
    PROCESSENTRY32W p{};p.dwSize=sizeof(p);need(Process32FirstW(snap.h,&p)!=0,"Process32First");
    do{if(p.th32ParentProcessID==pid)return true;}while(Process32NextW(snap.h,&p));
    need(GetLastError()==ERROR_NO_MORE_FILES,"Process32Next");return false;
}
class Activation final:public RuntimeClass<RuntimeClassFlags<ClassicCom>,IActivateAudioInterfaceCompletionHandler,FtmBase>{
public:
    Handle done{CreateEventW(nullptr,FALSE,FALSE,nullptr)};
    HRESULT status=E_PENDING;
    ComPtr<IAudioClient> client;
    STDMETHODIMP ActivateCompleted(IActivateAudioInterfaceAsyncOperation* op) override{
        HRESULT activate=E_PENDING;ComPtr<IUnknown> obj;status=op->GetActivateResult(&activate,&obj);
        if(SUCCEEDED(status))status=activate;
        if(SUCCEEDED(status))status=obj.As(&client);
        SetEvent(done.h);return S_OK;
    }
};
volatile LONG end_requested=0;
BOOL WINAPI interrupt(DWORD ev){if(ev==CTRL_C_EVENT || ev==CTRL_BREAK_EVENT){InterlockedExchange(&end_requested,1);return TRUE;}return FALSE;}
void put(FILE* f,const void* p,size_t n){if(n && fwrite(p,1,n,f)!=n)throw std::runtime_error("WAV write failed");}
void u32(FILE*f,uint32_t n){put(f,&n,4);}void u16(FILE*f,uint16_t n){put(f,&n,2);}
void header(FILE*f,uint64_t frames){need(frames*block<=0xffffffffULL-36,"RIFF size limit");auto n=uint32_t(frames*block);
    need(_fseeki64(f,0,SEEK_SET)==0,"WAV seek");put(f,"RIFF",4);u32(f,n+36);put(f,"WAVEfmt ",8);
    u32(f,16);u16(f,1);u16(f,2);u32(f,rate);u32(f,rate*block);u16(f,block);u16(f,16);put(f,"data",4);u32(f,n);
}
void silence(FILE* f,int64_t frames){static const BYTE z[4096]={};while(frames>0){size_t a=size_t(std::min<int64_t>(frames,sizeof(z)/block));put(f,z,a*block);frames-=a;}}
int capture(DWORD pid,const std::wstring& path,double seconds){
    Handle game(OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION|SYNCHRONIZE,FALSE,pid));need(!!game.h,"OpenProcess");
    wchar_t name[32768];DWORD n=32768;need(QueryFullProcessImageNameW(game.h,0,name,&n)!=0,"QueryFullProcessImageName");
    const wchar_t* base=wcsrchr(name,L'\\');need(base && _wcsicmp(base+1,L"MonsterHunterWilds.exe")==0,"PID is not MonsterHunterWilds.exe");
    need(!has_child(pid),"target already has child processes");
    std::wstring partial=path+L".partial",meta=path+L".json",stop_file=path+L".stop";
    need(GetFileAttributesW(path.c_str())==INVALID_FILE_ATTRIBUTES && GetFileAttributesW(meta.c_str())==INVALID_FILE_ATTRIBUTES &&
        GetFileAttributesW(stop_file.c_str())==INVALID_FILE_ATTRIBUTES,"output or stop file exists; use a new name");
    AUDIOCLIENT_ACTIVATION_PARAMS a{};a.ActivationType=AUDIOCLIENT_ACTIVATION_TYPE_PROCESS_LOOPBACK;
    a.ProcessLoopbackParams.TargetProcessId=pid;a.ProcessLoopbackParams.ProcessLoopbackMode=PROCESS_LOOPBACK_MODE_INCLUDE_TARGET_PROCESS_TREE;
    PROPVARIANT prop{};prop.vt=VT_BLOB;prop.blob.cbSize=sizeof(a);prop.blob.pBlobData=reinterpret_cast<BYTE*>(&a);
    auto activation=Make<Activation>();need(activation && activation->done.h,"activation event");
    ComPtr<IActivateAudioInterfaceAsyncOperation> async;ck(ActivateAudioInterfaceAsync(VIRTUAL_AUDIO_DEVICE_PROCESS_LOOPBACK,__uuidof(IAudioClient),&prop,activation.Get(),&async),"ActivateAudioInterfaceAsync");
    need(WaitForSingleObject(activation->done.h,10000)==WAIT_OBJECT_0,"activation timed out");ck(activation->status,"activate process loopback");
    auto client=activation->client;WAVEFORMATEX wf{};wf.wFormatTag=WAVE_FORMAT_PCM;wf.nChannels=2;wf.nSamplesPerSec=rate;wf.wBitsPerSample=16;wf.nBlockAlign=block;wf.nAvgBytesPerSec=rate*block;
    ck(client->Initialize(AUDCLNT_SHAREMODE_SHARED,AUDCLNT_STREAMFLAGS_LOOPBACK|AUDCLNT_STREAMFLAGS_EVENTCALLBACK,0,0,&wf,nullptr),"Initialize process loopback");
    Handle ready(CreateEventW(nullptr,FALSE,FALSE,nullptr));need(!!ready.h,"sample event");ck(client->SetEventHandle(ready.h),"SetEventHandle");
    ComPtr<IAudioCaptureClient> ac;ck(client->GetService(IID_PPV_ARGS(&ac)),"GetService");
    File wav;need(_wfopen_s(&wav.fp,partial.c_str(),L"wbx")==0,"create new WAV");
    bool publish=false, child=false;
    try {
        header(wav.fp,0);SetConsoleCtrlHandler(interrupt,TRUE);
        const auto start=qpc100();const auto utc=filetime_now();ck(client->Start(),"Start");
        int64_t frames=0,anchor=0, lastcheck=start, first_qpc=0, last_valid_qpc=0, first_device=-1;
        int64_t packets=0, discontinuities=0, time_errors=0, silent_frames=0, inserted=0, overlap=0, nonzero=0;
        int peak=0;const char* reason="duration";bool done=false;
        std::printf("READY pid=%lu start_qpc_100ns=%lld start_filetime_100ns=%llu rate=%u\n",pid,(long long)start,(unsigned long long)utc,rate);fflush(stdout);
        while(!done){
            WaitForSingleObject(ready.h,20);
            const auto now=qpc100();
            if(now-lastcheck>=1000000){child=has_child(pid);lastcheck=now;if(child)throw std::runtime_error("child appeared; recording discarded");}
            if(WaitForSingleObject(game.h,0)==WAIT_OBJECT_0){reason="game_exit";done=true;}
            if(seconds>0 && double(now-start)>=seconds*10000000.)done=true;
            if(InterlockedCompareExchange(&end_requested,0,0) || GetFileAttributesW(stop_file.c_str())!=INVALID_FILE_ATTRIBUTES){reason="requested";done=true;}
            UINT32 avail=0;ck(ac->GetNextPacketSize(&avail),"GetNextPacketSize");
            while(avail){
                BYTE* data=nullptr;UINT32 nf=0;DWORD flags=0;UINT64 dev=0,tick=0;
                ck(ac->GetBuffer(&data,&nf,&flags,&dev,&tick),"GetBuffer");
                if(!nf)break;
                auto packet_tick=int64_t(tick);bool badtime=(flags&AUDCLNT_BUFFERFLAGS_TIMESTAMP_ERROR)||tick==0||llabs(packet_tick-now)>30000000;
                if(badtime)++time_errors;
                if(flags&AUDCLNT_BUFFERFLAGS_DATA_DISCONTINUITY)++discontinuities;
                if(!packets){
                    first_device=int64_t(dev);first_qpc=badtime?0:packet_tick;
                    anchor=llround(double((badtime?now-int64_t(nf)*10000000/rate:packet_tick)-start)*rate/10000000.);
                }
                // Process-loopback can return the same device-frame position
                // for every packet. Sample counts are authoritative for
                // continuous audio. Resync only for a discontinuity or a
                // verified large QPC gap, not normal scheduling jitter.
                int64_t wanted=packets?frames:anchor;
                if(!badtime && packet_tick>last_valid_qpc){
                    const int64_t qframe=llround(double(packet_tick-start)*rate/10000000.);
                    if((flags&AUDCLNT_BUFFERFLAGS_DATA_DISCONTINUITY) || qframe-frames>rate/20)
                        wanted=qframe;
                    last_valid_qpc=packet_tick;
                }
                need(wanted<=frames+int64_t(rate)*300,"unexpected clock jump");
                if(wanted>frames){auto gap=wanted-frames;silence(wav.fp,gap);inserted+=gap;frames=wanted;}
                UINT32 skip=UINT32(std::min<int64_t>(nf,std::max<int64_t>(0,frames-wanted)));overlap+=skip;
                UINT32 keep=nf-skip;if(flags&AUDCLNT_BUFFERFLAGS_SILENT){silence(wav.fp,keep);silent_frames+=keep;}
                else{auto* samples=reinterpret_cast<const int16_t*>(data+size_t(skip)*block);
                    for(size_t i=0;i<size_t(keep)*2;i++){int v=std::abs(int(samples[i]));if(v){++nonzero;peak=std::max(peak,v);}}
                    put(wav.fp,samples,size_t(keep)*block);}
                frames+=keep;packets++;ck(ac->ReleaseBuffer(nf),"ReleaseBuffer");
                need(frames*block<=0xffffffffULL-36,"RIFF full");
                ck(ac->GetNextPacketSize(&avail),"GetNextPacketSize");
            }
        }
        const auto finish=qpc100();ck(client->Stop(),"Stop");
        child=has_child(pid);if(child)throw std::runtime_error("child appeared; recording discarded");
        int64_t expected=llround(double(finish-start)*rate/10000000.);
        if(expected>frames){auto gap=expected-frames;silence(wav.fp,gap);inserted+=gap;frames=expected;}
        header(wav.fp,frames);need(fclose(wav.fp)==0,"close WAV");wav.fp=nullptr;
        File note;need(_wfopen_s(&note.fp,meta.c_str(),L"wbx")==0,"create metadata");
        std::fprintf(note.fp,"{\"pid\":%lu,\"source\":\"MonsterHunterWilds.exe process loopback\",\"start_qpc_100ns\":%lld,\"start_filetime_100ns\":%llu,\"end_qpc_100ns\":%lld,\"first_packet_qpc_100ns\":%lld,\"first_device_frame\":%lld,\"rate\":%u,\"frames\":%lld,\"packets\":%lld,\"peak_pcm16\":%d,\"nonzero_samples\":%lld,\"silent_flag_frames\":%lld,\"silence_inserted_frames\":%lld,\"overlap_trim_frames\":%lld,\"discontinuities\":%lld,\"timestamp_errors\":%lld,\"end_reason\":\"%s\"}\n",pid,(long long)start,(unsigned long long)utc,(long long)finish,(long long)first_qpc,(long long)first_device,rate,(long long)frames,(long long)packets,peak,(long long)nonzero,(long long)silent_frames,(long long)inserted,(long long)overlap,(long long)discontinuities,(long long)time_errors,reason);
        need(fflush(note.fp)==0,"metadata write");need(MoveFileW(partial.c_str(),path.c_str())!=0,"publish WAV");publish=true;
        std::printf("DONE frames=%lld peak_pcm16=%d packets=%lld\n",(long long)frames,peak,(long long)packets);return 0;
    }catch(...){client->Stop();if(wav.fp){fclose(wav.fp);wav.fp=nullptr;}if(!publish)DeleteFileW(partial.c_str());throw;}
}
int wmain(int argc,wchar_t** argv){
    if(argc<3||argc>4){std::fwprintf(stderr,L"Usage: OrangeGameAudio.exe GAME_PID OUTPUT.wav [SECONDS]\nCreate OUTPUT.wav.stop or press Ctrl+C to finish early.\n");return 2;}
    wchar_t* end=nullptr;unsigned long pid=wcstoul(argv[1],&end,10);if(!pid||*end)return 2;
    double sec=0;if(argc==4){sec=wcstod(argv[3],&end);if(*end||!std::isfinite(sec)||sec<=0)return 2;}
    try{ck(CoInitializeEx(nullptr,COINIT_MULTITHREADED),"CoInitializeEx");int rc=capture(pid,argv[2],sec);CoUninitialize();return rc;}
    catch(const std::exception&e){std::fprintf(stderr,"Error: %s\n",e.what());return 1;}
}
