import XCTest
@testable import BookCore

final class ConfigurationTests:XCTestCase {
    func testExamplesAreRealAndTrialDoesNotSave()throws{
        let lease=try PreviewArchiveLease(prefix:"test-config-")
        let store=ProjectStore(root:lease.directory)
        for rules in [true,false] {
            let text=try ConfigurationImport.example(rules:rules)
            let file=lease.directory.appendingPathComponent("input.json")
            try Data(text.utf8).write(to:file)
            let parsed=try ConfigurationImport.check(Data(text.utf8))
            let read=try ConfigurationImport.check(ConfigurationImport.file(file))
            XCTAssertEqual(read.name,parsed.name)
            XCTAssertEqual(read.formats,parsed.formats)
            if rules {
                XCTAssertEqual(parsed.rule?.presets,read.rule?.presets)
                XCTAssertEqual(read.formats,"TXT")
                let result=try read.trial(in:store)
                XCTAssertTrue(result.canApply)
                XCTAssertTrue(result.rules.contains{$0.matches>0 && $0.title==RefinementPreset.downloadHints.title})
            }else{
                let t=try XCTUnwrap(read.template)
                let proof=try store.proof(t,book:nil)
                XCTAssertEqual(proof.draft.design?.typography?.sizeEm,1.15)
                XCTAssertEqual(proof.draft.design?.infoPage?.layout,.douban)
                let old=try TemplateStore(root:lease.directory).export(t)
                let migrated=try XCTUnwrap(ConfigurationImport.check(old).template)
                XCTAssertNotEqual(migrated.id,t.id)
                XCTAssertEqual(migrated.recipe.design?.edition,.paper)
            }
        }
        XCTAssertTrue(try TemplateStore(root:lease.directory).load().latest.isEmpty)
    }
    func testRejectedFieldsHavePaths()throws{
        // Foundation may serialize the same Double with different digits. Modify
        // the parsed object and prove that each fixture actually changed.
        func invalid(_ key:String,_ value:Any,rules:Bool=false)throws->Data{
            let example=try ConfigurationImport.example(rules:rules)
            var object=try XCTUnwrap(JSONSerialization.jsonObject(with:Data(example.utf8)) as? [String:Any])
            let original=try JSONSerialization.data(withJSONObject:object,options:.sortedKeys)
            object[key]=value
            let changed=try JSONSerialization.data(withJSONObject:object,options:.sortedKeys)
            XCTAssertNotEqual(original,changed,key)
            return changed
        }
        let cases:[(Data,String)]=[
            (try invalid("sizeEm",false),"sizeEm"),
            (try invalid("sizeEm",4),"sizeEm"),
            (try invalid("script","unsupported"),"script"),
            (try invalid("operations",["destroy","proseClean"],rules:true),"operations[0]")
        ]
        for (bad,path) in cases {
            XCTAssertThrowsError(try ConfigurationImport.check(bad),String(decoding:bad,as:UTF8.self)){
                XCTAssertEqual(($0 as? ConfigurationIssue)?.path,path)
            }
        }
        for op in RefinementPreset.allCases {XCTAssertTrue(try ConfigurationImport.schema().contains(op.rawValue))}
    }
}
