xquery version "3.1";

module namespace idx="http://teipublisher.com/index";

declare namespace tei="http://www.tei-c.org/ns/1.0";
declare namespace dbk="http://docbook.org/ns/docbook";
declare namespace xi="http://www.w3.org/2001/XInclude";

declare variable $idx:app-root :=
    let $rawPath := system:get-module-load-path()
    return
        (: strip the xmldb: part :)
        if (starts-with($rawPath, "xmldb:exist://")) then
            if (starts-with($rawPath, "xmldb:exist://embedded-eXist-server")) then
                substring($rawPath, 36)
            else
                substring($rawPath, 15)
        else
            $rawPath
    ;

(:~
 : Helper function called from collection.xconf to create index fields and facets.
 : This module needs to be loaded before collection.xconf starts indexing documents
 : and therefore should reside in the root of the app.
 :)
declare function idx:get-metadata($root as element(), $field as xs:string) {
    let $header := $root/tei:teiHeader
    return
        switch ($field)
            case "title" return
                string-join((
                    $header//tei:msDesc/tei:head, $header//tei:titleStmt/tei:title[@type = 'main'],
                    $header//tei:titleStmt/tei:title,
                    $root/dbk:info/dbk:title,
                    root($root)//article-meta/title-group/article-title,
                    root($root)//article-meta/title-group/subtitle
                ), " - ")
            case "author" return (
                $header//tei:correspDesc/tei:correspAction/tei:persName,
                $header//tei:titleStmt/tei:author,
                $root/dbk:info/dbk:author,
                root($root)//article-meta/contrib-group/contrib/name
            )
            case "language" return
                head((
                    $header//tei:langUsage/tei:language/@ident,
                    $root/@xml:lang,
                    $header/@xml:lang,
                    root($root)/*/@xml:lang
                ))
            case "date" return head((
                $header//tei:correspDesc/tei:correspAction/tei:date/@when,
                $header//tei:sourceDesc/(tei:bibl|tei:biblFull)/tei:publicationStmt/tei:date,
                $header//tei:sourceDesc/(tei:bibl|tei:biblFull)/tei:date/@when,
                $header//tei:fileDesc/tei:editionStmt/tei:edition/tei:date,
                $header//tei:publicationStmt/tei:date
            ))
            case "genre" return (
                idx:get-genre($header),
                root($root)//dbk:info/dbk:keywordset[@vocab="#genre"]/dbk:keyword,
                root($root)//article-meta/kwd-group[@kwd-group-type="genre"]/kwd
            )
            case "category" return
                (root($root)/tei:TEI/@n, "ZZZ")[1]
            case "feature" return (
                idx:get-classification($header, 'feature'),
                $root/dbk:info/dbk:keywordset[@vocab="#feature"]/dbk:keyword
            )
            case "form" return (
                idx:get-classification($header, 'form'),
                $root/dbk:info/dbk:keywordset[@vocab="#form"]/dbk:keyword
            )
            case "period" return (
                idx:get-classification($header, 'period'),
                $root/dbk:info/dbk:keywordset[@vocab="#period"]/dbk:keyword
            )
            case "content" return (
                root($root)//body,
                $root/dbk:section
            )
            case "place" return
                ($root//tei:placeName/string(), $root//tei:name[@type="place"]/string())
            case "person-id" return 
                for $id in ($root//tei:persName, $root//tei:rs[@type='person']) 
                return 
                    (if ($id/@ref) then $id/@ref/string() else (), if ($id/@key) then $id/@key/string() else ())
            case "place-id" return 
                for $id in ($root//tei:placeName, $root//tei:rs[@type='place']) 
                return 
                    (if ($id/@ref) then $id/@ref/string() else (), if ($id/@key) then $id/@key/string() else ())
            default return
                ()
};

declare function idx:get-genre($header as element()?) {
    for $target in $header//tei:textClass/tei:catRef[@scheme="#genre"]/@target
    let $category := id(substring($target, 2), doc($idx:app-root || "/data/taxonomy.xml"))
    return
        $category/ancestor-or-self::tei:category[parent::tei:category]/tei:catDesc
};

declare function idx:get-classification($header as element()?, $scheme as xs:string) {
    for $target in $header//tei:textClass/tei:catRef[@scheme="#" || $scheme]/@target
    let $category := id(substring($target, 2), doc($idx:app-root || "/data/taxonomy.xml"))
    return
        $category/ancestor-or-self::tei:category[parent::tei:category]/tei:catDesc
};
(: ==================================================================
 : FRUS search fields (hsg-jinks OP#1316).
 :
 : hsg-jinks's sitewide search filters FRUS documents by date through
 : Lucene fields on each division (frus-search-date-min/max for range
 : queries, hsg-date-min/max for fast sorting). hsg-shell indexed them
 : from the frus:doc-dateTime-min/-max attributes on each div (normalized
 : by the frus repo's schema/update-frus-doc-dates.xsl): the string
 : fields as translate(@frus:doc-dateTime-min, ':-', ''), the binary
 : fields as the attribute itself. frus-tei carries the same normalized
 : values in each division file's header, as the @notBefore and
 : @notAfter of teiHeader/profileDesc/settingDesc/setting/date[@type =
 : 'frus-doc-dateTime'], and the fields take them verbatim, as hsg-shell
 : did. A missing or empty attribute yields no field.
 :)

declare %private function idx:frus-doc-dateTime($div as element(tei:div), $attr as xs:string) as xs:string? {
    root($div)/tei:TEI/tei:teiHeader/tei:profileDesc/tei:settingDesc/tei:setting
        /tei:date[@type eq 'frus-doc-dateTime']/@*[local-name() eq $attr][. ne '']/string()
};

declare function idx:frus-date-min($div as element(tei:div)) as xs:dateTime? {
    idx:frus-doc-dateTime($div, 'notBefore') ! xs:dateTime(.)
};

declare function idx:frus-date-max($div as element(tei:div)) as xs:dateTime? {
    idx:frus-doc-dateTime($div, 'notAfter') ! xs:dateTime(.)
};

(: Range-queryable string form: the value with ':' and '-' removed, e.g.
 : 19850708T0000000500, as hsg-shell stored it and as hsg-jinks's
 : search.xqm builds its range endpoints. :)
declare function idx:frus-date-min-string($div as element(tei:div)) as xs:string? {
    idx:frus-doc-dateTime($div, 'notBefore') ! translate(., ':-', '')
};

declare function idx:frus-date-max-string($div as element(tei:div)) as xs:string? {
    idx:frus-doc-dateTime($div, 'notAfter') ! translate(., ':-', '')
};

(: The day of a division's earliest date (@notBefore), YYYY-MM-DD, for the
 : search timeline: the `date` field, and the hierarchical `date` facet of
 : its year, month and day, which counts a search's hits per year, month or
 : day from the index and filters a search to the dates picked on the
 : timeline. They are the field and facet the jinks timeline profile reads.
 : Every dated division has one; a division whose dates span several days
 : has its first. :)
declare function idx:frus-date-day($div as element(tei:div)) as xs:string? {
    let $min := idx:frus-doc-dateTime($div, 'notBefore')
    where matches($min, '^\d{4}-\d{2}-\d{2}')
    return substring($min, 1, 10)
};

declare function idx:frus-volume-id($div as element(tei:div)) as xs:string? {
    (root($div)//tei:teiHeader//tei:bibl[@type = 'frus-volume-id']/string(),
     root($div)/tei:TEI/@xml:id/string())[. ne ''][1]
};

declare function idx:frus-url($div as element(tei:div)) as xs:string? {
    idx:frus-volume-id($div) ! ('/historicaldocuments/' || . || '/' || $div/@xml:id)
};

declare function idx:frus-division-type($div as element(tei:div)) as xs:string? {
    root($div)//tei:teiHeader//tei:bibl[@type = 'frus-division-type']/string()[. ne ''][1]
};

(:~
 : Where search shows a division. "leaf" for a division whose text is all
 : its own: documents, and the front matter, back matter, chapters and
 : sections that include nothing but their own attachments. These are the
 : search results. "container" for a division that includes other
 : divisions (most chapters, subchapters and compilations): search rolls
 : these up above the results. Empty for a table of contents, which only
 : repeats the volume's headings, for a division not yet published (a
 : division type ending in "-pending", such as document-pending), and for
 : a file with no division type: search leaves all three out, and they get
 : no embedding.
 :
 : An attachment's xml:id is its owner's followed by "-a" and a number
 : (d297-a1, preface-a1): across frus-tei, an xi:include points at an
 : attachment exactly when its xpointer has that form.
 :)
declare function idx:frus-search-role($div as element(tei:div)) as xs:string? {
    let $type := idx:frus-division-type($div)
    let $subtype := root($div)//tei:teiHeader//tei:bibl[@type = 'frus-division-subtype']/string()
    let $attachment := '^' || replace($div/@xml:id, '([.\\?*+^$|(){}\[\]])', '\\$1') || '-a\d+$'
    return
        if (empty($type) or $type eq 'toc' or ends-with($type, '-pending') or $subtype = 'table-of-contents') then ()
        else if ($div//xi:include[not(matches(@xpointer, $attachment))]) then 'container'
        else 'leaf'
};
