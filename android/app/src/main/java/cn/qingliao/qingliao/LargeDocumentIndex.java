package cn.qingliao.qingliao;

import java.io.*;
import java.util.*;

/** Disk-backed text chunks. Retains at most a few chunks during extraction and search. */
public final class LargeDocumentIndex {
    private static final int CHUNK = 7800;
    private final File root;
    private final String id;
    private final long characters;
    private final int chunks;
    private LargeDocumentIndex(File root, String id, long characters, int chunks) {
        this.root=root; this.id=id; this.characters=characters; this.chunks=chunks;
    }
    private static void validate(String id) {
        if (id == null || !id.matches("[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}"))
            throw new IllegalArgumentException("文档标识无效，请重新添加文件");
    }
    public static Sink create(File root, String id, long maxCharacters) throws IOException {
        validate(id);
        if (!root.isDirectory() && !root.mkdirs()) throw new IOException("无法创建文档索引，请检查存储空间");
        return new Sink(root,id,maxCharacters);
    }
    public static LargeDocumentIndex open(File root, String id) throws IOException {
        validate(id);
        try(DataInputStream input=new DataInputStream(new FileInputStream(new File(root,id+".meta")))) {
            if(input.readInt()!=1) throw new IOException("文档索引版本不支持，请重新添加文件");
            long chars=input.readLong(); int chunks=input.readInt();
            if(chars<1 || chunks<1 || chunks>1000000)throw new IOException("文档索引损坏，请重新添加文件");
            return new LargeDocumentIndex(root,id,chars,chunks);
        } catch(FileNotFoundException e){throw new IOException("本地文档索引已丢失，请重新添加文件",e);}
    }
    /** Called on the native storage executor after history/pending references have been captured. */
    public static void prune(File root, Set<String> retainedIds) throws IOException {
        for(String id:retainedIds)validate(id);
        if(!root.exists())return;
        File canonicalRoot=root.getCanonicalFile();
        File expectedRoot=new File(root.getAbsoluteFile().getParentFile().getCanonicalFile(),root.getName());
        if(!canonicalRoot.equals(expectedRoot))throw new IOException("文档索引目录路径无效");
        File[] files=root.listFiles();
        if(files==null)throw new IOException("无法读取文档索引目录");
        for(File file:files) {
            String name=file.getName();
            if(!name.matches("[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\\.(chunks|meta|meta\\.tmp)"))continue;
            String id=name.substring(0,36);
            if(retainedIds.contains(id) && !name.endsWith(".meta.tmp"))continue;
            // Never follow symlinks, directories, or files resolving outside this exact root.
            File canonical=file.getCanonicalFile();
            if(!canonical.getParentFile().equals(canonicalRoot) || !canonical.equals(new File(canonicalRoot,name)) || !file.isFile())continue;
            if(!file.delete())throw new IOException("清理本地文档索引失败，请检查存储空间");
        }
    }
    public static long copyBounded(InputStream input, OutputStream output, long maximum) throws IOException {
        byte[] buffer=new byte[32768]; long count=0; int n;
        while((n=input.read(buffer))!=-1) {
            if(n>maximum-count)throw new IOException("文件超过 200 MB，请先拆分");
            output.write(buffer,0,n);count+=n;
        }
        return count;
    }
    public long characters(){return characters;}
    public String resolve(String query) throws IOException {
        // Broad questions use evenly spaced coverage; targeted questions rank every chunk.
        String normalized=query==null?"":query.toLowerCase(Locale.ROOT);
        List<String> terms=new ArrayList<>();
        for(String term:normalized.split("[^\\p{L}\\p{N}_]+")) {
            if(term.length()<2)continue;
            if(terms.size()>=64)break;
            terms.add(term);
            if(term.codePoints().anyMatch(c->c>=0x3400 && c<=0x9fff)) {
                for(int j=0;j<term.length()-1 && terms.size()<64;j++)terms.add(term.substring(j,j+2));
            }
        }
        boolean broad=terms.isEmpty() || normalized.matches("(?s).*(summari[sz]e|summary|overview|总结|概括|概述|通读|全文).*" );
        Set<Integer> samples=new HashSet<>();
        for(int i=0;i<Math.min(6,chunks);i++)samples.add(chunks==1?0:(int)((long)i*(chunks-1)/(Math.min(6,chunks)-1)));
        List<Part> selected=new ArrayList<>();
        try(DataInputStream input=new DataInputStream(new BufferedInputStream(new FileInputStream(new File(root,id+".chunks"))))) {
            for(int i=0;i<chunks;i++) {
                long offset=input.readLong(); int page=input.readInt(); String value=input.readUTF();
                double score=0;
                if(!broad) {
                    String lower=value.toLowerCase(Locale.ROOT);
                    for(String term:terms) {
                        int position=0, count=0;
                        while(count<20 && (position=lower.indexOf(term,position))>=0){count++;position+=term.length();}
                        if(count>0)score+=1+Math.log(count);
                    }
                }
                if(broad) {if(samples.contains(i))selected.add(new Part(offset,page,value,0));}
                else {
                    // Sampled chunks provide coverage only when no stronger match occupies the slot.
                    double rank=score>0?score:(samples.contains(i)?0:-1);
                    if(rank>=0) {
                        Part part=new Part(offset,page,value,rank);
                        if(selected.size()<6)selected.add(part);
                        else {
                            int worst=0;
                            for(int j=1;j<selected.size();j++)if(selected.get(j).score<selected.get(worst).score)worst=j;
                            if(rank>selected.get(worst).score)selected.set(worst,part);
                        }
                    }
                }
            }
        }
        selected.sort(Comparator.comparingLong(p->p.offset));
        StringBuilder out=new StringBuilder(48000);
        out.append("[本地已完整索引 ").append(characters).append(" 字符，共 ").append(chunks)
            .append(" 个分块。已扫描全部分块；以下仅为").append(broad?"跨全文均匀抽样":"与问题相关的选段")
            .append("，不代表全文已发送给模型。未选内容不能视为不存在。]\n");
        for(Part p:selected)out.append("\n[字符 ").append(p.offset).append("–").append(p.offset+p.text.length())
            .append(p.page>0?"，页/幻灯片 "+p.page:"").append("]\n").append(p.text);
        return out.toString();
    }
    private static final class Part {
        final long offset; final int page; final String text; final double score;
        Part(long offset,int page,String text,double score){this.offset=offset;this.page=page;this.text=text;this.score=score;}
    }
    public static final class Sink extends Writer {
        private final File root; private final String id; private final long maximum;
        private final DataOutputStream out; private final StringBuilder buffer=new StringBuilder(CHUNK);
        private long count=0; private int chunks=0,page=0; private boolean failed=false,closed=false,hasText=false;
        private Sink(File root,String id,long maximum) throws IOException {
            this.root=root;this.id=id;this.maximum=maximum;
            out=new DataOutputStream(new BufferedOutputStream(new FileOutputStream(new File(root,id+".chunks"))));
        }
        public void page(int page) throws IOException {flush();this.page=page;}
        public long characters(){return count;}
        @Override public void write(char[] value,int offset,int length) throws IOException {
            if(closed)throw new IOException("索引已关闭");
            if(length>maximum-count){failed=true;throw new IOException("解压后的文档文字超过本地索引容量，请拆分文件后重试");}

            int end=offset+length;
            while(offset<end) {
                int n=Math.min(CHUNK-buffer.length(),end-offset);
                for(int i=offset;i<offset+n;i++)if(!Character.isWhitespace(value[i]))hasText=true;
                buffer.append(value,offset,n);offset+=n;count+=n;
                if(buffer.length()==CHUNK)flush();
            }
        }
        @Override public void flush() throws IOException {
            if(buffer.length()==0)return;
            try {out.writeLong(count-buffer.length());out.writeInt(page);out.writeUTF(buffer.toString());chunks++;buffer.setLength(0);}
            catch(IOException e){failed=true;throw e;}
        }
        @Override public void close() throws IOException {
            if(closed)return;
            try {
                if(!failed)flush();out.close();
                if(!failed && hasText) {
                    File temp=new File(root,id+".meta.tmp");
                    try(DataOutputStream meta=new DataOutputStream(new FileOutputStream(temp))){meta.writeInt(1);meta.writeLong(count);meta.writeInt(chunks);}
                    if(!temp.renameTo(new File(root,id+".meta")))throw new IOException("保存文档索引失败");
                } else if(!failed)throw new IOException("未提取到文字；扫描 PDF 请先做 OCR，或上传页面截图");
            } finally {closed=true;if(failed || !hasText)new File(root,id+".chunks").delete();}
        }
    }
}




