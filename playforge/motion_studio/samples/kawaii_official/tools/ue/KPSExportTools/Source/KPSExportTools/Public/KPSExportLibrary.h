#pragma once

#include "CoreMinimal.h"
#include "Kismet/BlueprintFunctionLibrary.h"
#include "KPSExportLibrary.generated.h"

UCLASS()
class KPSEXPORTTOOLS_API UKPSExportLibrary : public UBlueprintFunctionLibrary
{
	GENERATED_BODY()

public:
	/** Export every reflected property of Object as "Name<TAB>Value" lines (UE ExportText format).
	 *  bOnlyNonDefault: skip values identical to the class default object. */
	UFUNCTION(BlueprintCallable, Category = "KPS Export")
	static FString ExportObjectProperties(UObject* Object, bool bOnlyNonDefault);

	/** Export one (possibly struct) property of Object as UE ExportText. */
	UFUNCTION(BlueprintCallable, Category = "KPS Export")
	static FString ExportPropertyText(UObject* Object, FName PropertyName);

	/** Export the members of struct property StructPropertyName as "Name<TAB>Value" lines. */
	UFUNCTION(BlueprintCallable, Category = "KPS Export")
	static FString ExportStructMembers(UObject* Object, FName StructPropertyName);
};
