package cn.qingliao.qingliao;
import java.io.*;
import java.nio.file.*;
import java.util.*;
import java.util.zip.*;
public final class PptxSlideOrderHarness {
 public static void main(String[] args) throws Exception {
  File deck=File.createTempFile("reordered-deck", ".pptx");
  try {
   writeDeck(deck,"slides/slide9.xml",false);
   try(ZipFile zip=new ZipFile(deck)) {
    List<ZipEntry> slides=PptxSlideOrder.entries(zip);
    check(slides.size()==2,"only presented slides");
    check(slides.get(0).getName().equals("ppt/slides/slide9.xml"),"respect relationship order rather than slide filename");
    check(slides.get(1).getName().equals("ppt/slides/slide1.xml"),"second presentation slide");
   }
   for(String target:new String[]{"../slides/slide9.xml","slides/%2e%2e/slide9.xml","https://example.com/slide.xml","slides\\slide9.xml"}) {
    writeDeck(deck,target,false); boolean denied=false;
    try(ZipFile zip=new ZipFile(deck)){PptxSlideOrder.entries(zip);}catch(IOException e){denied=true;}
    check(denied,"deny package unsafe target "+target);
   }
   writeDeck(deck,"slides/slide9.xml",true);boolean externalDenied=false;
   try(ZipFile zip=new ZipFile(deck)){PptxSlideOrder.entries(zip);}catch(IOException e){externalDenied=true;}
   check(externalDenied,"deny external slide relationship");
   System.out.println("PASS: PPTX presentation order, orphan exclusion, unsafe and external targets");
  } finally {deck.delete();}
 }
 static void writeDeck(File deck,String target,boolean external)throws Exception{
  try(ZipOutputStream out=new ZipOutputStream(new FileOutputStream(deck))){
   add(out,"ppt/presentation.xml","<p:presentation xmlns:p='http://schemas.openxmlformats.org/presentationml/2006/main' xmlns:r='http://schemas.openxmlformats.org/officeDocument/2006/relationships'><p:sldIdLst><p:sldId id='256' r:id='rId9'/><p:sldId id='257' r:id='rId1'/></p:sldIdLst></p:presentation>");
   add(out,"ppt/_rels/presentation.xml.rels","<Relationships xmlns='http://schemas.openxmlformats.org/package/2006/relationships'><Relationship Id='rId1' Type='http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide' Target='slides/slide1.xml'/><Relationship Id='rId9' Type='http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide' Target='"+target+"'"+(external?" TargetMode='External'":"")+"/></Relationships>");
   add(out,"ppt/slides/slide1.xml","SECOND");add(out,"ppt/slides/slide9.xml","FIRST");add(out,"ppt/slides/slide2.xml","ORPHAN");
  }
 }
 static void add(ZipOutputStream out,String name,String text)throws Exception{out.putNextEntry(new ZipEntry(name));out.write(text.getBytes("UTF-8"));out.closeEntry();}
 static void check(boolean value,String reason){if(!value)throw new AssertionError(reason);}
}
