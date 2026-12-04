package cn.qingliao.qingliao;
import java.io.*;
import java.nio.file.*;
import java.util.*;
public final class LargeDocumentIndexHarness {
 public static void main(String[] args) throws Exception {
  File root=Files.createTempDirectory("document-index-test").toFile();
  try {
   byte[] sample={1,2,3,4};
   ByteArrayOutputStream copied=new ByteArrayOutputStream();
   check(LargeDocumentIndex.copyBounded(new ByteArrayInputStream(sample),copied,4)==4,"accept exact input limit");
   boolean oversized=false;
   try {LargeDocumentIndex.copyBounded(new ByteArrayInputStream(sample),new ByteArrayOutputStream(),3);} catch(IOException e){oversized=true;}
   check(oversized,"reject input one byte above limit");
   String id=UUID.randomUUID().toString();
   try (LargeDocumentIndex.Sink sink=LargeDocumentIndex.create(root,id,220L*1024*1024)) {
    char[] block=new char[8192]; Arrays.fill(block,'a');
    for(int i=0;i<25600;i++) sink.write(block);
    sink.write("\nSUFFIX_UNIQUE_BLUEBIRD final evidence\n");
   }
   LargeDocumentIndex index=LargeDocumentIndex.open(root,id);
   check(index.characters()>209715200L,"must index all 200MiB plus suffix");
   String selected=index.resolve("SUFFIX_UNIQUE_BLUEBIRD");
   check(selected.contains("final evidence"),"retrieve suffix beyond 200MiB");
   check(selected.length()<50000,"bounded model excerpt");
   check(index.resolve("summarize").contains("final evidence"),"summary samples ending");
   check(index.resolve("summarize").contains("[字符 0–7800]"),"exact offsets across write boundaries");
   boolean rejected=false;
   try { LargeDocumentIndex.open(root,"../escape"); } catch(IllegalArgumentException e){rejected=true;}
   check(rejected,"reject unsafe id");
   String limited=UUID.randomUUID().toString(); boolean exhausted=false;
   try(LargeDocumentIndex.Sink sink=LargeDocumentIndex.create(root,limited,8)){sink.write("123456789");}
   catch(IOException e){exhausted=true;}
   check(exhausted,"expansion must fail explicitly");
   check(!new File(root,limited+".meta").exists(),"failed extraction must not publish");
   String abandoned=UUID.randomUUID().toString();
   for(String suffix:new String[]{".chunks",".meta",".meta.tmp"})Files.write(new File(root,abandoned+suffix).toPath(),new byte[]{1});
   File unknown=new File(root,"unrelated.meta");Files.write(unknown.toPath(),new byte[]{2});
   File unsafe=new File(root,UUID.randomUUID().toString()+".chunks");unsafe.mkdir();
   boolean invalidRetained=false;
   try {LargeDocumentIndex.prune(root,Collections.singleton("../escape"));}catch(IllegalArgumentException e){invalidRetained=true;}
   check(invalidRetained && new File(root,abandoned+".meta").exists(),"validate retained ids before deleting anything");
   boolean aliasDenied=false;
   try {LargeDocumentIndex.prune(new File(root,"."),Collections.emptySet());}catch(IOException e){aliasDenied=true;}
   check(aliasDenied && new File(root,id+".meta").exists(),"canonical root check precedes deletion");
   LargeDocumentIndex.prune(root,Collections.singleton(id));
   check(new File(root,id+".chunks").exists() && new File(root,id+".meta").exists(),"keep referenced index");
   for(String suffix:new String[]{".chunks",".meta",".meta.tmp"})check(!new File(root,abandoned+suffix).exists(),"prune abandoned index "+suffix);
   check(unknown.exists() && unsafe.isDirectory(),"leave unrelated paths and directories");
   System.out.println("PASS: full 200MiB streaming, suffix retrieval, broad summary, bounded excerpts, safe ids, explicit exhaustion, retained indexes, abandoned cleanup, root containment");
  } finally { try(java.util.stream.Stream<Path> paths=Files.walk(root.toPath())) {paths.sorted(Comparator.reverseOrder()).forEach(p->{try{Files.delete(p);}catch(IOException e){throw new RuntimeException(e);}});} }
 }
 static void check(boolean b,String message){if(!b)throw new AssertionError(message);}
}




